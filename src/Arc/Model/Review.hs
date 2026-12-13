-- | C46-C48. The review projection consumes admitted facts and Git observations.
module Arc.Model.Review
    ( RoundCap(..)
    , Limits(..)
    , ReviewContext(..)
    , ReviewOrigin(..)
    , Resolution(..)
    , Repair(..)
    , FileChange(..)
    , Edit
    , ReplayMethod(..)
    , ReplayOnto(..)
    , ReplayProof(..)
    , ordinaryReview
    , roundLimits
    , lineLimit
    , completedRounds
    , reviewSubject
    , eligibleState
    , finalReview
    , repairAllowed
    , identicalReplay
    ) where

import Arc.Model.Identifiers
import Arc.Model.Ledger
import Arc.Model.Ledger.Patchset qualified as Patchset
import Arc.Model.Observed ( newest )
import Arc.Model.Rewrite
import Arc.Model.Scope
import Arc.Model.State
import Arc.Model.State qualified as State

import Control.Applicative ( (<|>) )
import Control.Monad ( guard )
import Data.Char ( isSpace )
import Data.List ( nub )
import Data.Map.Strict ( Map )
import Data.Maybe ( listToMaybe )
import Numeric.Natural ( Natural )


data RoundCap = Unlimited | After Natural
  deriving stock (Eq, Ord, Show)

-- | A declaration on an opening, reviewed plan or captured milestone.
-- Only positive limits are admitted at declaration.
data Limits = Limits
  { admission :: !Admission
  , rounds    :: !(Maybe RoundCap)
  , maxLines  :: !(Maybe Natural)
  }
  deriving stock (Eq, Ord, Show)

data ReviewOrigin = LocalReview | ImportedReview { authority :: !Bool, trusted :: !Bool }
  deriving stock (Eq, Ord, Show)

data Resolution = Resolved
                | Fixed Revision Bool Bool Bool  -- ^ Commit, ancestor, exact non-merge patch-id, fix survives.
                | Deferred Admission Bool String Bool (Maybe String) -- ^ Authority, lead, home, available, override.
                | OtherRelease
  deriving stock (Eq, Ord, Show)

data FileChange = TextChange Natural Natural | BinaryChange
  deriving stock (Eq, Ord, Show)

data Repair = Repair
  { fromHead      :: !Revision
  , toHead        :: !Revision
  , reviewedBase  :: !Revision
  , latestBase    :: !Revision
  , commits       :: ![Revision]
  , reviewedPaths :: !(Maybe [FilePath])
  , fixDiff       :: !(Maybe [(FilePath, FileChange)])
  , dangerPaths   :: ![FilePath] -- ^ Actual paths matching declared danger rules.
  }
  deriving stock (Eq, Ord, Show)

-- | Each changed path names its old and new (object, mode), including absence.
type Edit = Map FilePath (Maybe (String, String), Maybe (String, String))

data ReplayMethod = Direct | Fallback [Edit] [Edit] | Composed | ContinuedOutside
  deriving stock (Eq, Ord, Show)

-- | C48. What a replay lands on: the change's integration target, or the
-- exact head of an open parent change it is stacked on.
data ReplayOnto = OntoTarget | OntoParent
  deriving stock (Eq, Ord, Show)

data ReplayProof = ReplayProof
  { sourceHead  :: !Revision
  , resultHead  :: !Revision
  , sourceBase  :: !Revision
  , resultBase  :: !Revision
  , oldEdit     :: !Edit
  , newEdit     :: !Edit
  , overridden  :: !Bool
  , method      :: !ReplayMethod
  , onto        :: !ReplayOnto
  }
  deriving stock (Eq, Ord, Show)

-- | Decision-time observations for the selected patchset and review.
-- An absent origin denotes a locally recorded event.
data ReviewContext = ReviewContext
  { opening       :: !(Maybe Limits)
  , plan          :: !(Maybe Limits)
  , milestone     :: !(Maybe Limits)
  , destination   :: !(Maybe Natural)
  , linePolicies  :: ![Natural]
  , override      :: !(Maybe (Admission, RoundCap))
  , origins       :: ![(EventId, ReviewOrigin)]
  , rewrites      :: !RewriteGraph
  , debtInputs    :: ![EventId]  -- ^ Imported obligations without waiver authority.
  , linked        :: ![(EventId, [FindingId])]
  , dataSafety    :: ![FindingId]
  , resolutions   :: ![(EventId, Resolution)]
  , repair        :: !(Maybe Repair)
  , replayProof   :: !(Maybe ReplayProof)
  , contracts     :: ![SiblingBrief]
  , ownPaths      :: !(Maybe [FilePath])
  , unproved      :: ![String]
  , partners      :: ![(Member, Partner)]
  }
  deriving stock (Eq, Ord, Show)

ordinaryReview :: ReviewContext
ordinaryReview = ReviewContext
  { opening = Nothing, plan = Nothing, milestone = Nothing
  , destination = Nothing, linePolicies = [], override = Nothing
  , origins = [], rewrites = noRewrites, debtInputs = [], linked = [], dataSafety = [], resolutions = []
  , repair = Nothing, replayProof = Nothing
  , contracts = [], ownPaths = Nothing, unproved = [], partners = []
  }

-- C46, C47. Each key inherits independently through the same source order.
authoritative :: ReviewContext -> [Limits]
authoritative context =
  [ s | Just s <- [context.opening, context.plan, context.milestone], s.admission /= FactsOnly ]

-- C46. Routing and authorization have separate defaults.
roundLimits :: ReviewContext -> (RoundCap, RoundCap)
roundLimits context = (routing, threshold)
  where
    declared = listToMaybe [ cap | s <- authoritative context, Just cap <- [s.rounds] ]
      <|> (After <$> context.destination)
    change = case context.override of
      Just (permit, cap) | permit /= FactsOnly -> Just cap
      _ -> Nothing
    routing = maybe (After 2) id (change <|> declared)
    threshold = maybe Unlimited (const routing) declared

-- C47
lineLimit :: ReviewContext -> Maybe Natural
lineLimit context =
  listToMaybe [ limit | s <- authoritative context, Just limit <- [s.maxLines] ]
    <|> case context.linePolicies of
          []     -> Nothing
          values -> Just (minimum values)

origin :: ReviewContext -> Verdict -> ReviewOrigin
origin context v = maybe LocalReview id (lookup v.event context.origins)

eligible :: ReviewContext -> Verdict -> Bool
eligible context v = admitted context v.event

admitted :: ReviewContext -> EventId -> Bool
admitted context event = case maybe LocalReview id (lookup event context.origins) of
  LocalReview -> True
  ImportedReview authority trusted -> authority && trusted

-- C46. Count the admitted history, including superseded requests.
completedRounds :: ReviewContext -> ChangeState -> Natural
completedRounds context state = fromIntegral (length (nub
  [ v.patchset | v <- state.verdicts, v.kind == ChangesRequested, eligible context v
               , Just _ <- [patchsetById state v.patchset] ]))

-- C8, C24, C46, C50. Only the decision view filters input-only debts.
-- The ledger retains them for the basis and coverage.
eligibleState :: ReviewContext -> ChangeState -> ChangeState
eligibleState context state = state
  { State.verdicts     = if null locals then filter (eligible context) state.verdicts else locals
  , State.debts        = filter (\d -> d.event `notElem` context.debtInputs) state.debts
  , State.dispositions = map project state.dispositions
  }
  where
    locals = filter ((== LocalReview) . origin context) state.verdicts
    project d = Disposition d.event d.finding $ admitted context d.event && case lookup d.event context.resolutions of
      Nothing -> d.resolved
      Just (Fixed _ ancestor exact survives) -> state.closed /= Nothing || not (null state.integrations)
        || any (\f -> f.findingId == d.finding && f.audit) state.findings
        || ((ancestor || exact) && survives)
      Just (Deferred admission lead home available reason) ->
        admission /= FactsOnly && lead && available && substantive home
        && (d.finding `notElem` context.dataSafety || maybe False substantive reason)
      Just _ -> True
    substantive = any (not . isSpace)

-- C39, C51. Project only the selected read. An obsolete broken anchor
-- cannot invalidate a fresh patchset's independent approval.
reviewSubject :: ReviewContext -> Patchset -> Either RewriteError Patchset
reviewSubject context recorded = do
  current <- reviewHead context.rewrites recorded.revision
  pure recorded { Patchset.revision = current }

-- C46. A live deferral releases a blocker but supplies no approval.
finalReview :: ReviewContext -> ChangeState -> Patchset -> Maybe Authorization
finalReview context history latest = do
  After n <- pure (snd (roundLimits context))
  guard (n > 0 && completedRounds context history >= n)
  let state = eligibleState context history
  request <- governingVerdict state
  guard (request.kind == ChangesRequested)
  recorded <- patchsetById state request.patchset
  reviewed <- either (const Nothing) Just (reviewSubject context recorded)
  guard (clearAt state reviewed && clearAt state latest && reviewed.brief == latest.brief)
  ids <- lookup request.event context.linked
  let blockers = [ f.findingId | f <- state.findings, f.blocking, not f.audit
                               , f.patchset == request.patchset, f.findingId `elem` ids ]
  guard (not (null blockers))
  tips <- traverse (triage state) blockers
  let fixes = [ rev | (_, event) <- tips, Just (Fixed rev _ _ _) <- [lookup event context.resolutions] ]
  guard (reviewed.patchsetId == latest.patchsetId || repairAllowed context reviewed latest fixes)
  pure (ReviewedWithFindings request.event tips)
  where
    triage state fid = do
      tip <- newest [ d | d <- state.dispositions, d.finding == fid ]
      resolution <- lookup tip.event context.resolutions
      guard (tip.resolved && resolution /= OtherRelease)
      pure (fid, tip.event)

clearAt :: ChangeState -> Patchset -> Bool
clearAt state ps = maybe True ((== ExternalApproved) . (.kind)) (externalVerdictAt state ps.revision)

-- C47
repairAllowed :: ReviewContext -> Patchset -> Patchset -> [Revision] -> Bool
repairAllowed context reviewed latest fixes = case context.repair of
  Just r | Just diff <- r.fixDiff, Just paths <- r.reviewedPaths ->
    r.fromHead == reviewed.revision && r.toHead == latest.revision
    && reviewed.ordinal < latest.ordinal && r.reviewedBase == r.latestBase
    && newest r.commits == Just latest.revision && all (`elem` fixes) r.commits
    && all (\(p, _) -> not (excluded context.contracts p)
        && (p `notElem` r.dangerPaths || p `elem` paths)) diff
    && maybe True (sum (map (size . snd) diff) <=) (lineLimit context)
  _ -> False
  where
    size BinaryChange = 0
    size (TextChange added removed) = added + removed

-- C48. The caller separately checks the original approval under destination policy.
identicalReplay :: ReviewContext -> ChangeState -> Patchset -> Verdict -> Maybe Authorization
identicalReplay context state latest verdict = do
  proof <- context.replayProof
  recorded <- patchsetById state verdict.patchset
  old <- either (const Nothing) Just (reviewSubject context recorded)
  guard (verdict.kind == Approved && verdict.provisional == Nothing && origin context verdict == LocalReview)
  guard (not (null proof.oldEdit))
  guard (proof.onto == OntoTarget)
  guard (old.ordinal < latest.ordinal && proof.sourceHead == old.revision && proof.resultHead == latest.revision)
  guard (clearAt state old && clearAt state latest && not proof.overridden && old.brief == latest.brief)
  guard (old.author == latest.author && old.contributors == latest.contributors
    && old.implementerModels == latest.implementerModels && proof.oldEdit == proof.newEdit)
  guard $ case proof.method of
    ContinuedOutside -> False
    Fallback before after -> not (null before) && before == after
    _ -> True
  pure (ReplayedIdentical verdict.event proof.sourceBase proof.resultBase)
