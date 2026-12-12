-- | C39, C51. Repository events and the evidence they can carry at one store.
module Arc.Model.Rewrite
    ( RewriteAdmission(..)
    , RewriteEvent(..)
    , RewriteStep(..)
    , Carry(..)
    , RewriteError(..)
    , RewriteGraph
    , ReferenceProof(..)
    , noRewrites
    , rewriteGraph
    , resolveRevision
    , reviewHead
    , referenceProof
    ) where

import Arc.Model.Identifiers

import Data.Graph ( SCC(..), stronglyConnComp )
import Data.Map.Strict ( Map )
import Data.Map.Strict qualified as Map
import Data.Set qualified as Set


-- | Bound to this event at the receiver. A claimed origin is insufficient.
data RewriteAdmission = RecordedHere | RewriteReceipt | HeldOnly
  deriving stock (Eq, Ord, Show)

data RewriteEvent = AssertMap RewriteAdmission (Map Revision RewriteStep)
                  | WithdrawMap RewriteAdmission EventId
  deriving stock (Eq, Ord, Show)

-- | The receiver's judgment includes the recreated parent history.
data Carry = SignatureOnly | RoleAddition | BreaksReview
  deriving stock (Eq, Ord, Show)

data RewriteStep = Successor Revision Carry | Dropped
  deriving stock (Eq, Ord, Show)

data RewriteError = MissingAssertion EventId
                  | ConflictingSuccessors Revision
                  | RewriteCycle [Revision]
                  | DroppedRevision Revision
                  | StaleReview Revision
  deriving stock (Eq, Ord, Show)

data RewriteGraph = RewriteGraph
  { active   :: !(Map Revision RewriteStep)
  , admitted :: !(Map Revision [Revision])
  }
  deriving stock (Eq, Ord, Show)

data ReferenceProof = Established | SetAside | Unproved
  deriving stock (Eq, Ord, Show)

noRewrites :: RewriteGraph
noRewrites = RewriteGraph Map.empty Map.empty

-- C51. Validate targets before filtering by admission. A withdrawal
-- cancels an assertion by event identity, never by endpoint.
rewriteGraph :: Map EventId RewriteEvent -> Either RewriteError RewriteGraph
rewriteGraph history = do
  mapM_ validate withdrawals
  active <- Map.traverseWithKey agree candidates
  case [ nodes | CyclicSCC nodes <- stronglyConnComp (vertices active) ] of
    cycleNodes : _ -> Left (RewriteCycle cycleNodes)
    []             -> Right RewriteGraph { active = active, admitted = admitted }
  where
    withdrawals = [ target | WithdrawMap _ target <- Map.elems history ]
    validate target = case Map.lookup target history of
      Just AssertMap {} -> Right ()
      _                 -> Left (MissingAssertion target)
    removed = Set.fromList [ target | WithdrawMap grant target <- Map.elems history, grant /= HeldOnly ]
    links = [ (event, old, step) | (event, AssertMap grant steps) <- Map.toList history
                                , grant /= HeldOnly, (old, step) <- Map.toList steps ]
    admitted = Map.fromListWith (<>) [ (old, [new]) | (_, old, Successor new _) <- links ]
    candidates = Map.fromListWith (<>)
      [ (old, [step]) | (event, old, step) <- links, event `Set.notMember` removed ]
    agree old steps = case Set.toList (Set.fromList (map destination steps)) of
      [Nothing]  -> Right Dropped
      [Just new] -> Right (Successor new (foldr max SignatureOnly [ c | Successor _ c <- steps ]))
      _          -> Left (ConflictingSuccessors old)
    vertices active = [ (old, old, [ new | Just new <- [destination step] ])
                      | (old, step) <- Map.toList active ]

destination :: RewriteStep -> Maybe Revision
destination Dropped           = Nothing
destination (Successor rev _) = Just rev

-- C51. A validated active graph has at most one finite path per source.
resolveRevision :: RewriteGraph -> Revision -> Maybe Revision
resolveRevision graph rev = case Map.lookup rev graph.active of
  Nothing   -> Just rev
  Just step -> destination step >>= resolveRevision graph

-- C39, C51. A later preserving step cannot repair a broken review chain.
reviewHead :: RewriteGraph -> Revision -> Either RewriteError Revision
reviewHead graph rev = case Map.lookup rev graph.active of
  Nothing                              -> Right rev
  Just Dropped                         -> Left (DroppedRevision rev)
  Just (Successor _ BreaksReview)       -> Left (StaleReview rev)
  Just (Successor next _)              -> reviewHead graph next

-- C51. A stored reference can name an intermediate successor. Following
-- both revisions to the same tip would also accept unrelated sources.
referenceProof :: RewriteGraph -> Revision -> Revision -> ReferenceProof
referenceProof graph original stored
  | reaches active   = Established
  | reaches admitted = SetAside
  | otherwise        = Unproved
  where
    active rev   = [ next | Just (Successor next _) <- [Map.lookup rev graph.active] ]
    admitted rev = Map.findWithDefault [] rev graph.admitted
    reaches next = search Set.empty [original]
      where
        search _    [] = False
        search seen (rev : rest)
          | rev == stored         = True
          | Set.member rev seen   = search seen rest
          | otherwise             = search (Set.insert rev seen) (next rev <> rest)
