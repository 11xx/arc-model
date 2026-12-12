{- | Comparing the model's answers with arc's.

Arc's vocabulary is coarser than the model's: five ways an approval can
fail to stand are one @no-valid-approval@, and a moved head shows up as an
invalid approval and missing gate evidence rather than as its own blocker.
The mapping here is the model's claim about how its grounds appear in
arc's answer; a case where the claim fails is a disagreement, and a
disagreement is classified, never dropped.

The execution channel compares 'execute' with @arc integrate --dry-run@.
arc keeps no decision to re-check: it re-evaluates readiness when asked to
integrate, and refuses a store without integration authority first (exit
17). So a permitted plan is a dry run that would integrate, and a refusal
is a dry run that refuses, with exit 17 exactly where the authority is
withheld, beside a check that names the blockers the model's own grounds
name under the observations of that moment.
-}
module Differential.Compare
    ( expected
    , Execution(..)
    , expectedExecution
    , executionText
    , compareExecution
    , expectedCoverage
    , recordedText
    , compareCoverage
    , Comparison(..)
    , Kind(..)
    , Adjudication(..)
    , compareAnswer
    , kindText
    ) where

import Arc.Model
import Arc.Model.Observations qualified as Observations
import Differential.Arc ( Answer(..), DryRun(..), PostIntegration(..), checkRefusedConflictingGates )
import Differential.IntegrationPlan ( PlanView(..), expectedPlan )
import Generators ( Built(..), build )
import Scenario ( ActorPick(..), GateMode(..), Scenario(..), TargetMode(..) )

import Data.Maybe ( fromMaybe, isJust, isNothing )
import Data.Set ( Set )
import Data.Set qualified as Set
import Data.Aeson ( Value(..), object, (.=) )
import Data.Aeson.Key qualified as Key
import Data.Aeson.KeyMap qualified as KM


-- | The blockers arc is expected to report for these grounds.
expected :: [Refusal] -> Set String
expected grounds = suppressApproval (Set.fromList (concatMap blockersOf grounds))
  where
    -- C11: iteration suppresses the approval blocker, including the
    -- invalid approval implied by a moved head or a missing patchset
    suppressApproval
      | RefusedIterating `elem` grounds = Set.delete "no-valid-approval"
      | otherwise                      = id
    blockersOf = \case
      -- arc refuses to check at all; the name is the differential's
      RefusedConflictingDeclarations _ -> [checkRefusedConflictingGates]
      RefusedClosed _                  -> ["closed"]
      RefusedIterating                 -> ["iterating"]
      RefusedBlockedBy _               -> ["blocked-by-changes"]
      RefusedNoPatchset                -> ["no-valid-approval", "gates-not-green"]
      -- arc binds approval validity and gate lookup to the head, so a moved
      -- or missing head invalidates both as well as being named, or not
      RefusedBranchMissing             -> ["branch-missing", "no-valid-approval", "gates-not-green"]
      RefusedRewrite _                 -> ["no-valid-approval"]
      RefusedHeadMoved _ _             -> ["no-valid-approval", "gates-not-green"]
      RefusedNeedsRebase               -> ["needs-rebase"]
      RefusedMergedTreeUnevaluated _   -> ["merged-tree-unevaluated"]
      RefusedBlockingFindings _        -> ["blocking-findings"]
      RefusedContestedVerdict _        -> ["no-valid-approval"]
      RefusedVerdictStands _ _         -> ["no-valid-approval"]
      RefusedExternalVerdictStands _ _ -> ["no-valid-approval"]
      RefusedStaleApproval _ _         -> ["no-valid-approval"]
      RefusedSelfApproval {}           -> ["no-valid-approval"]
      RefusedNoApproval                -> ["no-valid-approval"]
      RefusedGates _                   -> ["gates-not-green"]
      RefusedAcceptanceProbes _        -> ["acceptance-probes-not-green"]
      RefusedLandsWith _               -> ["lands-with"]
      RefusedSiblingsExcluded _        -> ["siblings-excluded"]
      RefusedSiblingsUnchanged _       -> ["siblings-unchanged"]
      RefusedItemsUnproved _           -> ["items-unproved"]
      RefusedHoldActive _              -> ["hold-active"]
      RefusedAuthorityWithheld         -> ["integration-mode"]
      -- refused only at execution, which a check never reaches
      RefusedActorUnestablished        -> []
      RefusedUndeclaredActor           -> []
      RefusedBasisMoved _              -> []
      RefusedDebt _                    -> []

-- | What an integration attempted after the moves would do, by the model.
data Execution = WouldIntegrate PlanView
               | AuthorityRefused (Set String)  -- ^ Refused for the store's missing authority, with the blockers the check beside it is expected to report.
               | StoodDown (Set String)         -- ^ Refused, with the blockers arc's re-evaluation is expected to report.
  deriving stock (Eq, Show)

executionText :: Execution -> String
executionText = \case
  WouldIntegrate plan      -> "{would integrate " <> show plan <> "}"
  AuthorityRefused refused -> "{exit 17, refused " <> unwords (Set.toList refused) <> "}"
  StoodDown refused        -> "{refused " <> unwords (Set.toList refused) <> "}"

{- | The model's execution, mapped onto what a dry run reports. A refusal is
expected to show as the blockers of the model's grounds under the
observations of execution time, since those are what arc reads when it
re-evaluates.
-}
expectedExecution :: Built -> Either Refusal ExecutionPlan -> Execution
expectedExecution built = \case
  Right plan                    -> WouldIntegrate (expectedPlan built plan)
  Left RefusedAuthorityWithheld -> AuthorityRefused reported
  Left _                        -> StoodDown reported
  where
    reported = expected (refusals built.executionObservation built.state)

compareExecution :: Scenario -> Execution -> DryRun -> Comparison
compareExecution = compareExecutionAs MayReread

compareExecutionAs :: Reread -> Scenario -> Execution -> DryRun -> Comparison
compareExecutionAs mode scenario wanted dry
  | executionAgrees wanted dry = Agreed
  | otherwise = orAdjudicated (adjudicateExecution scenario wanted dry) $
      orAdjudicated (adjudicateProbeExecution scenario dry) $ rereading mode scenario $ \reread ->
      let rebuilt = build reread in compareExecutionAs Literal reread (expectedExecution rebuilt rebuilt.execution) dry

-- | Whether a dry run is the model's execution. A dry run that would
-- integrate answers beside a check that is ready and names no blocker.
executionAgrees :: Execution -> DryRun -> Bool
executionAgrees wanted dry = case wanted of
  WouldIntegrate plan      -> dry.exit == 0 && dry.after.ready && Set.null dry.after.blockers && dry.plan == Just plan
  AuthorityRefused refused -> dry.exit == 17 && not dry.after.ready && dry.after.blockers == refused && dry.plan == Nothing
  StoodDown refused        -> dry.exit `notElem` [0, 17] && not dry.after.ready && dry.after.blockers == refused && dry.plan == Nothing

-- | An external approval beside a witnessed verdict is the same unsettled
-- basis difference as in the coverage channel. Every other field must agree.
adjudicateExecution :: Scenario -> Execution -> DryRun -> Maybe Adjudication
adjudicateExecution scenario wanted dry
  | scenario.externalVerdict == Just ExternalApproved
  , WouldIntegrate (PlanView (Object fields)) <- wanted
  , Just (Object authorization) <- KM.lookup (Key.fromString "authorization") fields
  , KM.member (Key.fromString "verdict") authorization
  , let external = object
          [ Key.fromString "revision" .= ("head" :: String), Key.fromString "verdict" .= ("approved" :: String)
          , Key.fromString "decided_by" .= ("upstream" :: String), Key.fromString "reference" .= ("upstream/1" :: String) ]
        both = PlanView (Object (KM.insert (Key.fromString "authorization")
          (Object (KM.insert (Key.fromString "external") external authorization)) fields))
  , executionAgrees (WouldIntegrate both) dry
  = Just Adjudication
      { kind = Unsettled
      , reason = "external beside local: arc records the external approval beside the witnessed verdict; the model's basis names the witnessed verdict alone"
      }
  | otherwise = Nothing

{- | The model's post-integration answers, mapped onto what arc records. An
authorization is the slots of arc's authorization basis it names:
'AuthorizedByVerdict' the verdict, 'AuthorizedByWaiver' the debt,
'AuthorizedByVerdictUnderWaiver' both, and 'AuthorizedByExternalVerdict'
the external approval. The audit verdict is the newest audit's; the open
findings are the audit findings nobody disposed of; a review is owed where
a debt authorized the merge and no read fulfilled it. The model's
@approved@ has no field in arc and is not compared: arc keeps the
authorization and the audit verdicts, which is the pair the model reads it
from.
-}
expectedCoverage :: Maybe Authorization -> CoverageAfterIntegration -> PostIntegration
expectedCoverage authorization coverage = PostIntegration
  { integrated        = isJust authorization
  , basis             = maybe Set.empty slotsOf authorization
  , auditVerdict      = verdictText <$> coverage.verdict
  , openAuditFindings = length coverage.openFindings
  , owed              = (isJust coverage.debt && isNothing coverage.read)
      || maybe False (isNothing . snd) coverage.deferredReview
  }
  where
    slotsOf = Set.fromList . \case
      ReviewedWithFindings {}            -> ["reviewed_with_findings"]
      ReplayedIdentical {}               -> ["verdict", "replayed-identical"]
      AuthorizedByVerdict _              -> ["verdict"]
      AuthorizedByWaiver _               -> ["debt"]
      AuthorizedByVerdictUnderWaiver _ _ -> ["verdict", "debt"]
      AuthorizedByExternalVerdict _      -> ["external"]
    verdictText = \case
      Approved         -> "approved"
      ChangesRequested -> "changes-requested"
      CommentOnly      -> "comment-only"

recordedText :: PostIntegration -> String
recordedText found
  | not found.integrated = "{not integrated}"
  | otherwise = "{basis " <> unwords (Set.toList found.basis)
      <> "; audit " <> fromMaybe "none" found.auditVerdict
      <> "; open audit findings " <> show found.openAuditFindings
      <> (if found.owed then "; review owed" else "") <> "}"

compareCoverage :: Scenario -> Built -> PostIntegration -> PostIntegration -> Comparison
compareCoverage = compareCoverageAs MayReread

compareCoverageAs :: Reread -> Scenario -> Built -> PostIntegration -> PostIntegration -> Comparison
compareCoverageAs mode scenario built wanted found
  | wanted == found = Agreed
  | otherwise       = orAdjudicated (adjudicateCoverage scenario built wanted found) $ rereading mode scenario $ \reread ->
      let rebuilt = build reread
      in compareCoverageAs Literal reread rebuilt (expectedCoverage (historicalAuthorization rebuilt.finalState) (coverageAfterIntegration rebuilt.finalState)) found

-- | The coverage disagreements that have been read and classified.
adjudicateCoverage :: Scenario -> Built -> PostIntegration -> PostIntegration -> Maybe Adjudication
adjudicateCoverage scenario _built wanted found
  -- an external approval beside the verdict arc witnessed: arc records both
  -- in the basis, the model's authorization names the witnessed verdict
  | wanted.basis == Set.fromList ["verdict"]
  , found.basis == Set.fromList ["verdict", "external"]
  , wanted.integrated == found.integrated
  , wanted.auditVerdict == found.auditVerdict
  , wanted.openAuditFindings == found.openAuditFindings
  , wanted.owed == found.owed
  , scenario.externalVerdict == Just ExternalApproved
  = Just Adjudication
      { kind   = Unsettled
      , reason = "external beside local: arc records the external approval beside the witnessed verdict; the model's basis names the witnessed verdict alone"
      }
  -- a verdict from an undeclared reviewer where policy requires a declared
  -- actor: arc refuses to record it, the model's ledger holds it, so arc's
  -- basis lacks the verdict the model's names beside a waiver
  | scenario.policy.requireDeclaredActor
  , scenario.reviewer == Just ActorAssumed
  , Set.member "verdict" wanted.basis
  , found.basis == Set.delete "verdict" wanted.basis
  , wanted.integrated == found.integrated
  , wanted.auditVerdict == found.auditVerdict
  , wanted.openAuditFindings == found.openAuditFindings
  , wanted.owed == found.owed
  = Just Adjudication
      { kind   = Encoding
      , reason = "undeclared reviewer: arc refuses to record a verdict nobody declared where policy requires a declared actor; the model's ledger holds it"
      }
  | otherwise = Nothing


{- | The scenario as the plan replays it. arc reads gate and policy
declarations from the target's commits (C12), so the plan moves a
declaration or a policy by committing it on the target, and the target moves
with it: a declaration moved after the evidence leaves the head behind a
target nobody evaluated the merge with, and a policy moved after the
decision moves the target beside it. Nothing where the scenario moves
neither.
-}
asCommittedOnTarget :: Scenario -> Maybe Scenario
asCommittedOnTarget scenario
  | declarationMoved || scenario.policyAfter = Just scenario
      { Scenario.targetMode  = if declarationMoved && scenario.targetMode /= TargetConflicting then TargetBehind else scenario.targetMode
      , Scenario.targetAfter = scenario.targetAfter || scenario.policyAfter
      }
  | otherwise = Nothing
  where
    declarationMoved = scenario.gateMode == EvidenceShapeMoved

{- | A disagreement the plan's own encoding explains: arc's answer is the
model's for the scenario as the plan replays it, agreed or adjudicated as
that scenario would be.
-}
explainedBy :: Scenario -> (Scenario -> Comparison) -> Comparison
explainedBy scenario compareReread = case asCommittedOnTarget scenario of
  Just replayed | compareReread replayed /= Disagreed -> Adjudicated Adjudication
    { kind   = Encoding
    , reason = "a declaration or policy committed on the target moves the target too (C12), which the scenario does not state; arc answers as the model does with the target moved as well"
    }
  _otherwise -> Disagreed

{- | Whether a disagreement may be explained by rereading the scenario. The
reread is compared literally: the reading applies again to its own output,
so a reread that could reread would recurse without end.
-}
data Reread = MayReread
            | Literal

rereading :: Reread -> Scenario -> (Scenario -> Comparison) -> Comparison
rereading = \case
  MayReread -> explainedBy
  Literal   -> \_ _ -> Disagreed

-- | A reading that explains arc's answer outright is asked first; a class of
-- the history's own shape is asked only of a disagreement no reading
-- explains.
orAdjudicated :: Maybe Adjudication -> Comparison -> Comparison
orAdjudicated rule = \case
  Disagreed -> maybe Disagreed Adjudicated rule
  moved     -> moved

-- | Which side is wrong, or whether the contract is unsettled. An encoding
-- difference is a fact about the CLI's shape, not about either decision.
data Kind = RustDefect
          | ModelDefect
          | Unsettled
          | Encoding
  deriving stock (Eq, Ord, Show)

kindText :: Kind -> String
kindText = \case
  RustDefect  -> "rust-defect"
  ModelDefect -> "model-defect"
  Unsettled   -> "unsettled"
  Encoding    -> "encoding"

data Adjudication = Adjudication
  { kind   :: !Kind
  , reason :: !String
  }
  deriving stock (Eq, Show)

data Comparison = Agreed
                | Adjudicated Adjudication
                | Disagreed
  deriving stock (Eq, Show)

-- | Compare the expected blockers with arc's answer. Blockers the model does
-- not represent are disagreements in their own right: the model made no
-- claim about them, and a replay that produces one says the fixture drifted
-- from the scenario.
compareAnswer :: Scenario -> Set String -> Answer -> Comparison
compareAnswer = compareAnswerAs MayReread

compareAnswerAs :: Reread -> Scenario -> Set String -> Answer -> Comparison
compareAnswerAs mode scenario wanted answer
  | wanted == answer.blockers && Set.null wanted == answer.ready = Agreed
  | otherwise = orAdjudicated (adjudicateProbeAnswer scenario answer) $ rereading mode scenario $ \reread ->
      let rebuilt = build reread in compareAnswerAs Literal reread (expected (refusals rebuilt.observation rebuilt.state)) answer

-- C15/C42: observing commands cannot create a checkout for a probe. The
-- replay keeps neither its evaluated merge checkout nor a closed old head.
unobservedContent :: Scenario -> Observations -> Maybe Observations
unobservedContent scenario observations
  | needsCheckout = Just observations
      { Observations.environments = [ (probe, Omitted) | (probe, _) <- observations.environments ] }
  | otherwise = Nothing
  where
    closed = (build scenario).state.closed /= Nothing
    needsCheckout
      | closed    = scenario.headMoved
      | otherwise = scenario.targetMode == TargetBehindEvaluated

probeObservationDifference :: Adjudication
probeObservationDifference = Adjudication
  { kind   = Encoding
  , reason = "C15/C42: the scenario supplies a probe identity, but the observing command has no clean checkout of the evaluated content; omitting only that observation gives arc's exact answer"
  }

adjudicateProbeAnswer :: Scenario -> Answer -> Maybe Adjudication
adjudicateProbeAnswer scenario answer = do
  let built = build scenario
  observed <- unobservedContent scenario built.observation
  let grounds = expected (refusals observed built.state)
  if answer.blockers == grounds && answer.ready == Set.null grounds
    then Just probeObservationDifference
    else Nothing

adjudicateProbeExecution :: Scenario -> DryRun -> Maybe Adjudication
adjudicateProbeExecution scenario dry = do
  let built = build scenario
  observed <- unobservedContent scenario built.executionObservation
  let rebuilt = built { Generators.executionObservation = observed }
      wanted = expectedExecution rebuilt (execute observed built.state (decide observed built.state))
  if executionAgrees wanted dry then Just probeObservationDifference else Nothing
