{- | Validation of a requested action.

'evaluate' reads a replayed history and the observations, and answers with
every ground on which the integration is refused, or with the basis it
would rest on when no ground stands. The grounds are a set listed in a
fixed presentation order; 'decide' is the first listed or the basis. 'execute' re-checks that the basis still
holds before producing a plan; 'recordIntegration' is the separate step
that puts the effect in the ledger. A permission alone never records
anything.
-}
module Arc.Model.Decision
    ( evaluate
    , refusals
    , decide
    , authorizationFor
    , contestedRefusal
    , gateEvidence
    , gateEvidenceFor
    , publicationEvidence
    , PublicationRefusal(..)
    , publicationAt
    , newestWaiver
    , execute
    , ExecutionPlan(..)
    , recordIntegration
    ) where

import Arc.Model.Basis
import Arc.Model.Declaration qualified as Declaration
import Arc.Model.Gate
import Arc.Model.Identifiers
import Arc.Model.Ledger
import Arc.Model.Ledger.Integration qualified as Integration
import Arc.Model.Observations ( IntegrationAuthority(..), Observations, TargetRelation(..) )
import Arc.Model.Observations qualified as Observations
import Arc.Model.Observed
import Arc.Model.Policy ( Policy )
import Arc.Model.Policy qualified as Policy
import Arc.Model.Probe ( probeRefusals )
import Arc.Model.Review
import Arc.Model.Rewrite ( resolveRevision )
import Arc.Model.Scope
import Arc.Model.State
import Arc.Model.State qualified as State

import Control.Applicative ( (<|>) )
import Data.Bifunctor ( first )
import Data.List.NonEmpty ( NonEmpty(..) )
import Data.List.NonEmpty qualified as NE
import Data.Maybe ( fromMaybe, listToMaybe )
import Data.Set qualified as Set


-- C11, C12, C23
{- | Every ground on which the integration is refused, in presentation
order, or the basis it would rest on. The grounds are independent readings of the
same history: a moved head and an unevaluated gate are both reported, and
neither hides the other. Gate declarations two policy layers disagree on
are the one exception: there is no declaration set to evaluate against, so
that refusal stands alone. Iteration suppresses approval grounds while
its own ground and every other blocker stand.
-}
evaluate :: Observations -> ChangeState -> Either (NonEmpty Refusal) DecisionBasis
evaluate observations state
  | not (null observations.conflictingGates) = Left (RefusedConflictingDeclarations observations.conflictingGates :| [])
  | otherwise                                = evaluateDeclared observations state

-- C2, C51
-- | 'evaluate' under one declaration set, where a closed change is judged:
-- at its latest patchset's head and that head's own tree, with neither its
-- branch nor its target read.
evaluateDeclared :: Observations -> ChangeState -> Either (NonEmpty Refusal) DecisionBasis
evaluateDeclared observations state = evaluateJudged judged state
  where
    judged = case (state.closed, latestPatchset state) of
      (Just _, Just patchset) -> observations
        { Observations.head           = Observed patchset.revision
        , Observations.targetRelation = HeadContainsTarget
        , Observations.evaluatedTree  = patchset.tree
        }
      _open -> observations

-- C1, C2, C3, C5, C10, C11, C19, C20, C51
-- | 'evaluate' under one declaration set, as judged. It reads, so it never
-- refuses the invoker's identity; 'execute' does. A store without
-- integration authority is one more ground beside the rest.
evaluateJudged :: Observations -> ChangeState -> Either (NonEmpty Refusal) DecisionBasis
evaluateJudged observations history = case latestPatchset state of
  Nothing       -> Left (NE.prependList preliminary (RefusedNoPatchset :| []))
  Just recorded ->
    let subject = case state.closed of
          Just _  -> Right recorded
          Nothing -> first RefusedRewrite (reviewSubject context recorded)
        current = case state.closed of
          Just _  -> Just recorded.revision
          Nothing -> resolveRevision context.rewrites recorded.revision
        patchset = either (const recorded) id subject
        authorization = do
          latest <- subject
          case finalReview context history latest of
            Just final -> Right final
            Nothing    -> authorize context policy state latest
        gates         = gateEvidence observations state
        probes        = probeRefusals state patchset
        grounds       = concat
          [ preliminary
          , case observations.head of
              Omitted       -> [RefusedBranchMissing]
              Observed seen -> [ RefusedHeadMoved seen expected | Just expected <- [current], seen /= expected ]
          , [ RefusedNeedsRebase | needsRebase ]
          , [ RefusedMergedTreeUnevaluated observations.evaluatedTree | mergedTreeUnevaluated ]
          , [ RefusedBlockingFindings openFindings | not (null openFindings) ]
          , if state.iterating then [] else either pure (const []) authorization
          , either (pure . RefusedGates) (const []) gates
          , [ RefusedAcceptanceProbes probes | not (null probes) ]
          , [ RefusedSiblingsUnchanged scope | scope.unchangedBlock ]
          , [ RefusedSiblingsExcluded scope | scope.excludedBlock ]
          , [ RefusedItemsUnproved context.unproved | not (null context.unproved) ]
          , [ RefusedHoldActive hold | Just hold <- [Set.lookupMin state.holds] ]
          ]
    in case (NE.nonEmpty grounds, authorization, gates) of
      (Just standing, _, _)         -> Left standing
      (Nothing, Right by, Right on) -> Right (basisOn patchset by on)
      (Nothing, Left refusal, _)    -> Left (refusal :| [])
      (Nothing, _, Left refused)    -> Left (RefusedGates refused :| [])
  where
    context      = observations.review
    state        = eligibleState context history
    scope        = siblings context.contracts context.ownPaths
    partners     = blockingPartners context.partners
    policy       = observations.policy
    openFindings = openBlockingFindings state
    blockedBy    = [ change | (change, Nothing) <- observations.prerequisites ]
    preliminary  = concat
      [ [ RefusedAuthorityWithheld | observations.authority == AuthorityWithheld ]
      , [ RefusedClosed closure | Just closure <- [state.closed] ]
      , [ RefusedIterating | state.iterating ]
      , [ RefusedBlockedBy blockedBy | not (null blockedBy) ]
      , [ RefusedLandsWith partners | not (null partners) ]
      ]
    -- a head that does not merge with its target, or that a fast-forward
    -- cannot reach because the target moved past it
    needsRebase = case observations.targetRelation of
      HeadConflictsWithTarget -> True
      HeadBehindTarget        -> policy.shape == Policy.ShapeFastForwardOnly
      HeadContainsTarget      -> False
    -- a merge nobody ran any required gate on: evidence at the head says
    -- nothing about content neither branch committed
    required =
      [ gate
      | (gate, wanted) <- observations.requiredGates
      , maybe True (Declaration.declarationApplies Declaration.Integration)
          (listToMaybe [ d | d <- observations.declarations, d.declarationId == wanted ])
      ]
    mergedTreeUnevaluated
      =  observations.targetRelation == HeadBehindTarget
      && not (null required)
      && not (any (\v -> v.gate `elem` required && Declaration.evidenceEvent v.gateEvent == Declaration.Integration && v.tree == observations.evaluatedTree) state.verifications)
    basisOn patchset authorization gates = DecisionBasis
      { patchset         = patchset.patchsetId
      , head             = patchset.revision
      , tree             = observations.evaluatedTree
      , targetBranch     = observations.targetBranch
      , target           = observations.target
      , policy           = policy
      , authorization    = authorization
      , debts            = map (.debtId) (debtsForPatchset history patchset.patchsetId)
      , gates            = gates
      , declarations     =
          [ (gate, declaration)
          | (gate, _, wanted) <- gates
          , declaration <- observations.declarations
          , declaration.declarationId == wanted
          ]
      , prerequisites    = [ (change, closure) | (change, Just closure) <- observations.prerequisites ]
      , consumedFindings = openFindings
      , consumedHolds    = []
      }

-- C23
-- | The grounds alone, empty when the integration is permitted.
refusals :: Observations -> ChangeState -> [Refusal]
refusals observations state = either NE.toList (const []) (evaluate observations state)

-- C23
-- | Decide whether an integration is permitted now: the first standing
-- ground, or the basis.
decide :: Observations -> ChangeState -> Decision
decide observations state = either (Refused . NE.head) Permitted (evaluate observations state)

-- C4, C5, C6, C8, C9, C19
{- | The recorded approval or waiver that lets this patchset stand.

A refusal recorded on the current patchset, local or external, is the
answer: a waiver declares a missing review and does not clear one that was
given. Otherwise a local approval authorizes, then an external approval of
exactly this head where it may count alone, because arc cannot verify who
gave it, and only then a waiver: for an absent approval, or to let a
rejected self-approval stand. A waiver beside an approval that stands
without it authorizes nothing.
-}
authorizationFor :: Policy -> ChangeState -> Patchset -> Either Refusal Authorization
authorizationFor = authorize ordinaryReview

-- C5, C8. A fork can lack an approval without carrying a veto. Only an
-- applicable waiver can answer that absence while the tips still compete.
contestedRefusal :: ChangeState -> Patchset -> Maybe [EventId]
contestedRefusal state patchset
  | _ : _ : _ <- tips
  , any refuses tips || newestWaiver state patchset.patchsetId == Nothing = Just (map (.event) tips)
  | otherwise = Nothing
  where
    tips = activeVerdicts state
    refuses v = v.patchset == patchset.patchsetId && v.kind /= Approved

-- C8, C48
authorize :: ReviewContext -> Policy -> ChangeState -> Patchset -> Either Refusal Authorization
authorize context policy state patchset
  | Just tips <- contestedRefusal state patchset = Left (RefusedContestedVerdict tips)
  | Just verdict <- governing, verdict.kind /= Approved, verdict.patchset == patchset.patchsetId
      = Left (RefusedVerdictStands verdict.kind verdict.event)
  | Just external <- externalHere, external.kind /= ExternalApproved
      = Left (RefusedExternalVerdictStands external.kind external.event)
  | verdictContested state, Just debt <- waiver = Right (AuthorizedByWaiver debt.debtId)
  | otherwise = case witnessed of
      Right authorization -> Right authorization
      Left refusal        -> maybe (Left refusal) Right (externalAuthorization <|> waived refusal)
  where
    governing    = governingVerdict state
    externalHere = externalVerdictAt state patchset.revision
    waiver       = newestWaiver state patchset.patchsetId
    witnessed = case governing of
      Nothing -> Left RefusedNoApproval
      Just verdict
        | verdict.kind == Approved && verdict.patchset == patchset.patchsetId ->
            if selfApprovalRejected verdict
              then Left (RefusedSelfApproval verdict.event (effectiveActor verdict) (effectiveContributors patchset))
              else Right (AuthorizedByVerdict verdict.event)
        | not (selfApprovalRejected verdict)
        , Just carried <- identicalReplay context state patchset verdict -> Right carried
        | verdict.kind == Approved -> Left (RefusedStaleApproval verdict.event verdict.patchset)
        | otherwise                -> Left RefusedNoApproval
    externalAuthorization = case externalHere of
      Just external
        | external.kind == ExternalApproved, Policy.externalApprovalCountsAlone policy -> Just (AuthorizedByExternalVerdict external.event)
      _absent -> Nothing
    waived = \case
      RefusedSelfApproval event _ _ -> (AuthorizedByVerdictUnderWaiver event . (.debtId)) <$> waiver
      _absent                       -> AuthorizedByWaiver . (.debtId) <$> waiver
    selfApprovalRejected verdict
      = Policy.independenceOwed policy
      && (verdict.assumed || effectiveActor verdict `Set.member` effectiveContributors patchset || implementerModelMatch patchset verdict.model)

-- C6, C7
{- | The newest debt whose waiver binds to exactly this patchset. Later
declarations for the same patchset win; a declaration for any other
patchset waives nothing here.
-}
newestWaiver :: ChangeState -> PatchsetId -> Maybe Debt
newestWaiver state patchset = newest (debtsForPatchset state patchset)

-- C3, C12, C13, C15, C16, C19
{- | Read every required gate against the evaluated tree and the environment
its probe yields here. A gate that is required but not declared is refused
like any other missing evidence.
-}
gateEvidence :: Observations -> ChangeState -> Either [GateRefusal] [(GateName, EventId, DeclarationId)]
gateEvidence = gateEvidenceFor Declaration.Integration

-- C12, C14
gateEvidenceFor :: Declaration.GateEvent -> Observations -> ChangeState -> Either [GateRefusal] [(GateName, EventId, DeclarationId)]
gateEvidenceFor operation observations state =
  case [ refusal | (_, _, Left refusal) <- results ] of
    []      -> Right [ evidence | Just evidence <- map toEvidence results ]
    refused -> Left refused
  where
    results =
      [ (gate, declaration, gateGreenFor operation gate declaration observations.evaluatedTree (environmentFor declaration) waived state.verifications)
      | (gate, wanted) <- observations.requiredGates
      , let declaration = lookupDeclaration wanted
      , maybe True (Declaration.declarationApplies operation) declaration
      ]
    waived = (.revision) <$> dirtyTreeWaiver state
    lookupDeclaration wanted = listToMaybe [ d | d <- observations.declarations, d.declarationId == wanted ]
    environmentFor declaration = fromMaybe Omitted $ do
      probe <- declaration >>= (.environment)
      lookup probe observations.environments
    toEvidence = \case
      (gate, Just declaration, Right reading) -> case reading.coverage of
        Covered event -> Just (gate, event, declaration.declarationId)
        _uncovered    -> Nothing
      _refused -> Nothing

-- C30
-- | The complete publication tier at one observed branch tree. Its selected
-- profile and effective declarations are observations; no change or approval
-- authorizes this local guard.
publicationEvidence
  :: TreeId
  -> [(GateName, Declaration.Declaration)]
  -> [(ProbeCommand, Observed EnvironmentId)]
  -> [Verification]
  -> Either [GateRefusal] [(GateName, EventId, DeclarationId)]
publicationEvidence tree declarations environments verifications =
  case [ refusal | (_, _, Left refusal) <- results ] of
    []      -> Right [ (gate, event, declaration.declarationId) | (gate, declaration, Right reading) <- results, Covered event <- [reading.coverage] ]
    refused -> Left refused
  where
    results =
      [ (gate, declaration, gateGreenFor Declaration.Publication gate (Just declaration) tree (environmentFor declaration) Nothing verifications)
      | (gate, declaration) <- declarations
      , Declaration.declarationApplies Declaration.Publication declaration
      ]
    environmentFor declaration = fromMaybe Omitted (declaration.environment >>= (`lookup` environments))

data PublicationRefusal = PublicationRevisionMoved Revision Revision
                        | PublicationGates [GateRefusal]
  deriving stock (Eq, Ord, Show)

-- C30
-- | A caller's queued revision must still be the observed local branch head.
publicationAt
  :: Revision
  -> Maybe Revision
  -> TreeId
  -> [(GateName, Declaration.Declaration)]
  -> [(ProbeCommand, Observed EnvironmentId)]
  -> [Verification]
  -> Either PublicationRefusal [(GateName, EventId, DeclarationId)]
publicationAt current required tree declarations environments verifications
  | Just queued <- required, queued /= current = Left (PublicationRevisionMoved queued current)
  | otherwise = first PublicationGates (publicationEvidence tree declarations environments verifications)

-- C2, C12, C18, C20
-- | Execute under current observations and history. Authority and actor
-- requirements precede readiness; an earlier decision grants no authority.
execute :: Observations -> ChangeState -> Decision -> Either Refusal ExecutionPlan
execute observations state _earlier
  | observations.authority == AuthorityWithheld = Left RefusedAuthorityWithheld
  | observations.invoker == Omitted             = Left RefusedActorUnestablished
  | declaredActorRequired && not observations.invokerDeclared
                                                = Left RefusedUndeclaredActor
  | otherwise = case evaluate observations state of
      Left grounds -> Left (NE.head grounds)
      Right basis  -> Right ExecutionPlan { integration = integration basis }
  where
    declaredActorRequired = observations.appendRequiresDeclaredActor || observations.policy.requireDeclaredActor
    integration basis = IntegrationRecord
      { event            = EventId 0
      , patchset         = basis.patchset
      , head             = basis.head
      , targetBranch     = basis.targetBranch
      , targetBefore     = basis.target
      , tree             = basis.tree
      , authorization    = basis.authorization
      , gates            = basis.gates
      , declarations     = basis.declarations
      , prerequisites    = basis.prerequisites
      , consumedFindings = basis.consumedFindings
      , consumedHolds    = basis.consumedHolds
      , policy           = basis.policy
      }

-- | The plan an execution produced. Holding one proves nothing about the
-- world; only 'recordIntegration' puts it in the ledger.
newtype ExecutionPlan = ExecutionPlan { integration :: IntegrationRecord }
  deriving stock (Eq, Ord, Show)

-- C20
-- | Record the effect. An integration event carries the plan's basis, so a
-- later review can never rewrite what the merge relied upon.
recordIntegration :: EventId -> ExecutionPlan -> ChangeState -> ChangeState
recordIntegration event plan state = state { State.integrations = state.integrations <> [record] }
  where
    record = plan.integration { Integration.event = event }
