{- | What a decision rests on, and why it refused.

A permission is not a boolean. It is a basis naming the exact facts the
model relied upon, so a reader can check every one of them against the
ledger. A refusal is a structured reason, not a sentence.
-}
module Arc.Model.Basis
    ( Decision(..)
    , DecisionBasis(..)
    , DebtRefusal(..)
    , debtRefusalText
    , Refusal(..)
    , MovedFact(..)
    , refusalTag
    , refusalText
    , basisText
    , isPermitted
    ) where

import Arc.Model.Gate ( GateRefusal, gateRefusalText )
import Arc.Model.Declaration ( Declaration )
import Arc.Model.Identifiers
import Arc.Model.Ledger ( Authorization, Closure, ExternalKind, VerdictKind )
import Arc.Model.Policy ( Policy )
import Arc.Model.Probe ( ProbeRefusal, probeRefusalText )
import Arc.Model.Rewrite ( RewriteError )
import Arc.Model.Scope ( Member, ScopeReport )

import Data.Set ( Set )


-- | What an integration would rest on if it ran now.
data DecisionBasis = DecisionBasis
  { patchset         :: !PatchsetId
  , head             :: !Revision
  , tree             :: !TreeId
  , targetBranch     :: !TargetBranch
  , target           :: !Revision
  , policy           :: !Policy
  , authorization    :: !Authorization
  , debts            :: ![DebtId]                              -- ^ Every debt bound to the patchset when the decision was taken, whether or not the authorization consumed it.
  , gates            :: ![(GateName, EventId, DeclarationId)]  -- ^ One covered, passing evaluation per required gate.
  , declarations     :: ![(GateName, Declaration)]            -- ^ Normalized values consumed by required gates.
  , prerequisites    :: ![(ChangeId, EventId)]                 -- ^ Each prerequisite and the closure that integrated it.
  , consumedFindings :: ![FindingId]                           -- ^ The blocking-finding vector that had to be empty.
  , consumedHolds    :: ![HoldId]                              -- ^ The hold vector that had to be empty.
  }
  deriving stock (Eq, Ord, Show)

data Decision = Permitted DecisionBasis
              | Refused Refusal
  deriving stock (Eq, Ord, Show)

isPermitted :: Decision -> Bool
isPermitted (Permitted _) = True
isPermitted (Refused _)   = False

-- | A fact that moved between the decision and the requested execution,
-- as the recorded basis against the one rebuilt when execution computes
-- readiness again. The recorded basis is not reusable.
data MovedFact = MovedHead Revision Revision
               | MovedTarget Revision Revision
               | MovedTree TreeId TreeId
               | MovedPolicy Policy Policy
               | MovedPatchset PatchsetId PatchsetId
               | MovedAuthorization Authorization Authorization
               | MovedDebts [DebtId] [DebtId]
               | MovedGates [(GateName, EventId, DeclarationId)] [(GateName, EventId, DeclarationId)]
               | MovedDeclarations [(GateName, Declaration)] [(GateName, Declaration)]
               | MovedPrerequisites [(ChangeId, EventId)] [(ChangeId, EventId)]
               | MovedReadiness [Refusal]  -- ^ Readiness computed again refuses, on these grounds, so no basis can be rebuilt.
  deriving stock (Eq, Ord, Show)

{- | Why an integration is refused. A missing actor, an undeclared effective author, and a moved basis
arise only when a decision is executed. Every other is a ground a decision
can stand on; a missing branch is also refused at execution, and a store
without integration authority is refused there before anything else.
-}
data Refusal = RefusedConflictingDeclarations [GateName]
             | RefusedClosed Closure
             | RefusedIterating
             | RefusedNoPatchset
             | RefusedBlockedBy [ChangeId]
             | RefusedBranchMissing
             | RefusedHeadMoved Revision Revision
             | RefusedRewrite RewriteError
             | RefusedNeedsRebase
             | RefusedMergedTreeUnevaluated TreeId
             | RefusedBlockingFindings [FindingId]
             | RefusedContestedVerdict [EventId]
             | RefusedVerdictStands VerdictKind EventId
             | RefusedExternalVerdictStands ExternalKind EventId
             | RefusedStaleApproval EventId PatchsetId
             | RefusedSelfApproval EventId ActorId (Set ActorId)
             | RefusedNoApproval
             | RefusedGates [GateRefusal]
             | RefusedAcceptanceProbes [ProbeRefusal]
             | RefusedLandsWith [Member]
             | RefusedSiblingsUnchanged ScopeReport
             | RefusedSiblingsExcluded ScopeReport
             | RefusedItemsUnproved [String]
             | RefusedHoldActive HoldId
             | RefusedAuthorityWithheld
             | RefusedActorUnestablished
             | RefusedUndeclaredActor
             | RefusedBasisMoved [MovedFact]
             | RefusedDebt DebtRefusal
  deriving stock (Eq, Ord, Show)

-- | Why a debt declaration is refused, whether it is made, planned or
-- executed.
data DebtRefusal = ReadOnOtherKind               -- ^ A read was named for a kind that records none.
                 | NoVerdictToRead               -- ^ The patchset the debt covers has no verdict to name.
                 | ReadNotAVerdict EventId       -- ^ The named read is not one of the patchset's verdicts.
                 | EligibleAssessment            -- ^ The assessment says the read counts: there is no debt to record.
                 | NoReasonForIneligible         -- ^ An ineligible-review debt names neither an assessment nor a qualifier.
  deriving stock (Eq, Ord, Show)

debtRefusalText :: DebtRefusal -> String
debtRefusalText = \case
  ReadOnOtherKind         -> "a read is named only for an ineligible-review debt"
  NoVerdictToRead         -> "the patchset has no verdict to name as the read"
  ReadNotAVerdict event   -> "the event " <> show event <> " is not a verdict of the patchset"
  EligibleAssessment      -> "an eligible assessment records no debt: the read counts"
  NoReasonForIneligible   -> "an ineligible-review debt needs an assessment or a qualifier"


-- | A stable short name for a refusal, for test output and mutant
-- comparison.
refusalTag :: Refusal -> String
refusalTag = \case
  RefusedConflictingDeclarations _ -> "conflicting-declarations"
  RefusedClosed _                  -> "closed"
  RefusedIterating                 -> "iterating"
  RefusedNoPatchset                -> "no-patchset"
  RefusedBlockedBy _               -> "blocked-by"
  RefusedBranchMissing             -> "branch-missing"
  RefusedRewrite _                 -> "review-anchor-invalid"
  RefusedHeadMoved _ _             -> "head-moved"
  RefusedNeedsRebase               -> "needs-rebase"
  RefusedMergedTreeUnevaluated _   -> "merged-tree-unevaluated"
  RefusedBlockingFindings _        -> "blocking-findings"
  RefusedContestedVerdict _        -> "contested-verdict"
  RefusedVerdictStands _ _         -> "verdict-stands"
  RefusedExternalVerdictStands _ _ -> "external-verdict-stands"
  RefusedStaleApproval _ _         -> "stale-approval"
  RefusedSelfApproval {}           -> "self-approval"
  RefusedNoApproval                -> "no-approval"
  RefusedGates _                   -> "gates"
  RefusedAcceptanceProbes _        -> "acceptance-probes"
  RefusedLandsWith _               -> "lands-with"
  RefusedSiblingsUnchanged _       -> "siblings-unchanged"
  RefusedSiblingsExcluded _        -> "siblings-excluded"
  RefusedItemsUnproved _           -> "items-unproved"
  RefusedHoldActive _              -> "hold-active"
  RefusedActorUnestablished        -> "actor-unestablished"
  RefusedUndeclaredActor           -> "undeclared-actor"
  RefusedAuthorityWithheld         -> "authority-withheld"
  RefusedBasisMoved _              -> "basis-moved"
  RefusedDebt _                    -> "debt-declaration"

refusalText :: Refusal -> String
refusalText = \case
  RefusedConflictingDeclarations gates
    -> "policy layers declare these gates differently, so there is nothing to evaluate: " <> unwords (map show gates)
  RefusedClosed _           -> "the change is closed"
  RefusedIterating          -> "the change declares it is iterating"
  RefusedNoPatchset         -> "no patchset is recorded"
  RefusedBlockedBy changes  -> "blocked by " <> unwords (map show changes)
  RefusedBranchMissing      -> "the change's branch is gone"
  RefusedNeedsRebase        -> "the head does not merge with its target, or is behind it under ff-only"
  RefusedMergedTreeUnevaluated tree
    -> "no required gate was evaluated at the merged tree " <> show tree
  RefusedNoApproval         -> "no approval and no waiver is recorded"
  RefusedGates refusals     -> unwords (map gateRefusalText refusals)
  RefusedAcceptanceProbes refusals
    -> unwords (map probeRefusalText refusals)
  RefusedLandsWith links    -> "unsatisfied landing links " <> show links
  RefusedSiblingsUnchanged scope -> "unproved sibling changes " <> show scope
  RefusedSiblingsExcluded scope -> "excluded sibling paths " <> show scope
  RefusedItemsUnproved items -> "unproved items " <> unwords items
  RefusedHoldActive hold    -> "hold " <> show hold <> " is active"
  RefusedActorUnestablished -> "no acting identity was established"
  RefusedUndeclaredActor    -> "the acting identity is not declared and policy requires one"
  RefusedAuthorityWithheld  -> "this replica does not hold integration authority"
  RefusedBasisMoved moved   -> "the basis moved: " <> unwords (map movedText moved)
  RefusedDebt refusal       -> debtRefusalText refusal
  RefusedRewrite problem -> "unusable review anchor: " <> show problem
  RefusedHeadMoved observed recorded
    -> "head " <> show observed <> " is not the recorded patchset head " <> show recorded
  RefusedBlockingFindings findings
    -> "blocking findings are open: " <> unwords (map show findings)
  RefusedContestedVerdict events
    -> "the verdict chain is contested: " <> unwords (map show events)
  RefusedVerdictStands kind event
    -> "a " <> show kind <> " verdict at " <> show event <> " stands on the current patchset"
  RefusedExternalVerdictStands kind event
    -> "an external " <> show kind <> " decision at " <> show event <> " stands on the current head"
  RefusedStaleApproval event patchset
    -> "the approval at " <> show event <> " binds to " <> show patchset <> ", not the latest patchset"
  RefusedSelfApproval event actor contributors
    -> "approval at " <> show event <> " from " <> show actor
    <> " is not independent of contributors " <> show contributors
  where
    movedText = \case
      MovedHead before after     -> "head " <> show before <> " -> " <> show after
      MovedTarget before after   -> "target " <> show before <> " -> " <> show after
      MovedTree before after     -> "tree " <> show before <> " -> " <> show after
      MovedPolicy before after   -> "policy " <> show before <> " -> " <> show after
      MovedPatchset before after -> "patchset " <> show before <> " -> " <> show after
      MovedAuthorization before after -> "authorization " <> show before <> " -> " <> show after
      MovedDebts before after    -> "debts " <> show before <> " -> " <> show after
      MovedGates before after    -> "gates " <> show before <> " -> " <> show after
      MovedDeclarations before after -> "declarations " <> show before <> " -> " <> show after
      MovedPrerequisites before after -> "prerequisites " <> show before <> " -> " <> show after
      MovedReadiness grounds     -> "readiness refuses: " <> unwords (map refusalTag grounds)

basisText :: DecisionBasis -> String
basisText basis = unwords
  [ "patchset="      <> show basis.patchset
  , "head="          <> show basis.head
  , "tree="          <> show basis.tree
  , "target="        <> show basis.target
  , "authorization=" <> show basis.authorization
  ]
