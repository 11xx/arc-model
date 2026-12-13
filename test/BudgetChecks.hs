{-# LANGUAGE OverloadedStrings #-}
-- | C30, C31, C32, C33 and C45: budget modes, and named answers for the sealed budget replay.
module BudgetChecks ( budgetChecks, budgetProperties, budgetAnswers ) where

import Arc.Model
import BudgetCase ( Case(..) )
import BudgetCase qualified as Case
import Generators ( Built(..), build )
import Render
import Scenario qualified as S

import Data.Aeson ( Value, object, (.=) )
import Data.Either ( isRight )
import Data.Maybe ( isJust )
import Data.Set qualified as Set
import Test.QuickCheck


gate :: GateName
gate = GateName "test"

now :: Instant
now = Instant 2000

suspension :: BudgetSuspension
suspension = BudgetSuspension (SuspensionId 1) LocalLedger (ActorId "lead") "busy host" (Instant 1000) (Instant 60000) Set.empty Nothing

-- | A layer that budgets the gate, with its gate key and table key.
budgeted :: Maybe BudgetMode -> Maybe BudgetMode -> LayerBudgetMode
budgeted = LayerBudgetMode True

judge :: GateEvent -> BudgetMode -> BudgetRunTiming -> [BudgetSuspension] -> BudgetJudgment
judge operation mode timing = judgeGateBudget operation mode gate GatePass BudgetDeclarationValid timing now

budgetChecks :: [Check]
budgetChecks =
  [ expectEq "mode/default: an unmarked budgeted gate stays legacy"
      Legacy
      (effectiveBudgetMode [budgeted Nothing Nothing, budgeted Nothing Nothing])
  , expectEq "mode/layers: the strictest layer wins, so a head cannot weaken its destination"
      Legacy
      (effectiveBudgetMode [budgeted (Just Legacy) Nothing, budgeted (Just Advisory) Nothing])
  , expectEq "mode/layers: an unmarked head layer contributes legacy beside an advisory destination"
      Legacy
      (effectiveBudgetMode [budgeted (Just Advisory) Nothing, budgeted Nothing Nothing])
  , expectEq "mode/layers: a head may tighten an advisory destination to hard"
      Hard
      (effectiveBudgetMode [budgeted (Just Advisory) Nothing, budgeted (Just Hard) Nothing])
  , expectEq "mode/layers: agreeing advisory layers stay advisory"
      Advisory
      (effectiveBudgetMode [budgeted (Just Advisory) Nothing, budgeted Nothing (Just Advisory)])
  , expectEq "mode/layers: a layer that budgets no gate contributes only its table mode"
      Hard
      (effectiveBudgetMode [budgeted (Just Advisory) Nothing, LayerBudgetMode False Nothing (Just Hard)])
  , expectEq "mode/layers: a layer with no budget and no mode contributes nothing"
      Advisory
      (effectiveBudgetMode [budgeted (Just Advisory) Nothing, LayerBudgetMode False Nothing Nothing])
  , expectEq "mode/publication: advisory resolves to legacy"
      Legacy
      (surfaceBudgetMode Publication Advisory)
  , expectEq "mode/publication: hard stays hard"
      Hard
      (surfaceBudgetMode Publication Hard)
  , expectEq "advisory/integration: a completed measured slow pass is an advisory overrun"
      BudgetAdvisoryOverrun
      (judge Integration Advisory RunOverBudget [])
  , expectEq "advisory/publication: the same slow pass is refused"
      (BudgetRefused BudgetRefusedOverBudget)
      (judge Publication Advisory RunOverBudget [])
  , expectEq "legacy/integration: a slow pass with no excuse or suspension is refused"
      (BudgetRefused BudgetRefusedOverBudget)
      (judge Integration Legacy RunOverBudget [])
  , expectEq "hard/integration: a slow pass is refused"
      (BudgetRefused BudgetRefusedOverBudget)
      (judge Integration Hard RunOverBudget [])
  , expectEq "hard/suspension: an active suspension accepts nothing"
      (BudgetRefused BudgetRefusedOverBudget)
      (judge Integration Hard RunOverBudget [suspension])
  , expectEq "hard/busy-host: an excuse accepts nothing"
      (BudgetRefused BudgetRefusedOverBudget)
      (judge Integration Hard RunBusyHostExcused [])
  , expectEq "legacy/busy-host: an excuse accepts"
      BudgetExcused
      (judge Integration Legacy RunBusyHostExcused [])
  , expectEq "advisory/suspension: an active suspension labels the accepted run"
      (BudgetSuspended (SuspensionId 1))
      (judge Integration Advisory RunOverBudget [suspension])
  , expectEq "advisory/unmeasured: missing timing still refuses"
      (BudgetRefused BudgetRefusedUnmeasured)
      (judge Integration Advisory RunUnmeasured [])
  , expectEq "advisory/failure: a failing or timed-out run still refuses"
      (BudgetRefused (BudgetRefusedGateOutcome GateFail))
      (judgeGateBudget Integration Advisory gate GateFail BudgetDeclarationValid RunOverBudget now [])
  , expectEq "advisory/declaration: a missing required budget still blocks"
      (BudgetRefused (BudgetRefusedDeclaration (BudgetMissingRequiredGate gate)))
      (judgeGateBudget Integration Advisory gate GatePass (BudgetMissingRequiredGate gate) RunOverBudget now [])
  , expectTrue "advisory/seed: an advisory overrun never becomes raise evidence"
      "an advisory overrun must not earn a raise"
      (not (eligibleAsRaiseEvidence GatePass RunOverBudget RecordedAdvisoryOverrun)
        && eligibleAsRaiseEvidence GatePass RunOverBudget RecordedPlain)
  , expectTrue "advisory/seed: an advisory overrun never becomes a reference or base-pass seed"
      "an advisory overrun must not seed a reference or a base pass"
      (not (eligibleAsWorkReference GatePass RunOverBudget RecordedAdvisoryOverrun)
        && not (eligibleAsBasePassSeed GatePass RunOverBudget RecordedAdvisoryOverrun))
  ]

budgetProperties :: [(String, Property)]
budgetProperties =
  [ ("budget mode: a layer added to any set never loosens the effective mode",
      forAll ((,) <$> listOf layerGen <*> layerGen) $ \(layers, extra) ->
        not (any (isJust . layerBudgetMode) layers)
          || effectiveBudgetMode (extra : layers) >= effectiveBudgetMode layers)
  , ("budget mode: no mode accepts a failure, an unmeasured run or a declaration error",
      forAll ((,,,,) <$> elements [Integration, Publication] <*> elements [minBound .. maxBound]
                     <*> elements [GatePass, GateFail, GateNotAdmitted]
                     <*> elements [BudgetDeclarationValid, BudgetMissingRequiredGate gate, BudgetExcessiveTotal, BudgetOverOperatorCeiling]
                     <*> elements [RunWithinBudget, RunOverBudget, RunUnmeasured, RunBusyHostExcused]) $
        \(operation, mode, result, health, timing) ->
          let accepted = budgetAccepts (judgeGateBudget operation mode gate result health timing now [suspension])
          in accepted ==> result == GatePass && health == BudgetDeclarationValid && timing /= RunUnmeasured)
  , ("budget mode: an advisory overrun arises only for integration under advisory mode",
      forAll ((,,) <$> elements [Integration, Publication] <*> elements [minBound .. maxBound]
                   <*> elements [RunWithinBudget, RunOverBudget, RunUnmeasured, RunBusyHostExcused]) $
        \(operation, mode, timing) ->
          judge operation mode timing [] == BudgetAdvisoryOverrun
            ==> operation == Integration && mode == Advisory && timing == RunOverBudget)
  , ("budget mode: publication judges advisory exactly as legacy",
      forAll ((,) <$> elements [RunWithinBudget, RunOverBudget, RunUnmeasured, RunBusyHostExcused] <*> elements [[], [suspension]]) $
        \(timing, suspensions) ->
          judge Publication Advisory timing suspensions == judge Publication Legacy timing suspensions)
  ]

layerGen :: Gen LayerBudgetMode
layerGen = LayerBudgetMode <$> arbitrary <*> modeGen <*> modeGen
  where
    modeGen = elements [Nothing, Just Advisory, Just Legacy, Just Hard]

-- sealed replay answers

slow :: Maybe BudgetMode -> Case
slow mode = Case Approved S.EvidenceCovered GatePass RunOverBudget (replicate 2 (budgeted mode Nothing)) [] True []

fast :: Maybe BudgetMode -> Case
fast mode = (slow mode) { Case.timing = RunWithinBudget }

moved :: Maybe BudgetMode -> Maybe BudgetMode -> Case
moved destination proposed = (slow Nothing) { Case.layers = [budgeted destination Nothing, budgeted proposed Nothing] }

table :: Maybe BudgetMode -> Maybe BudgetMode -> Case
table gateKey tableKey = (slow Nothing) { Case.layers = replicate 2 (budgeted gateKey tableKey) }

judged :: GateEvent -> Case -> BudgetJudgment
judged operation c = judgeGateBudget operation (effectiveBudgetMode c.layers) gate c.result BudgetDeclarationValid c.timing now c.suspensions

-- | The verify exit, check exit, whether the gates blocker is absent, and the
-- budget label for the runs whose label the documentation names.
answer :: Case -> Value
answer c = object (["verify" .= verifyCode, "check" .= checkCode, "gates" .= gatesGreen] <> named)
  where
    built          = build S.defaultScenario { S.verdict = c.verdict, S.gateMode = c.gateMode }
    standing       = refusals built.observation built.state
    reviewBlocked  = any (not . gateRefusal) standing
    structural     = any gateRefusal standing
    trailersValid  = null c.witnesses || isRight (validateGateTrailers c.witnesses [])
    declared       = trailersValid && c.declarations
    judgment       = judged Integration c
    gatesGreen     = declared && not structural && budgetAccepts judgment
    verifyCode     = fromEnum (not (declared && budgetAccepts judgment)) :: Int
    checkCode
      | reviewBlocked   = 3 :: Int
      | not gatesGreen  = 5
      | otherwise       = 0
    answered = declared && not structural
    named = case judgment of
      BudgetAdvisoryOverrun | answered -> ["verdict" .= ("advisory-overrun" :: String)]
      BudgetSuspended _     | answered -> ["verdict" .= ("suspended" :: String)]
      _other                           -> []
    gateRefusal (RefusedGates _) = True
    gateRefusal _other           = False

-- | Whether integration executes once the checked history is ready: 0 or 1.
integrated :: Case -> Value
integrated c = object ["integrate" .= (fromEnum (not (budgetAccepts (judged Integration c))) :: Int)]

-- | Whether the strict publication surface accepts the run: 0 or 1.
published :: Case -> Value
published c = object ["publication" .= (fromEnum (not (budgetAccepts (judged Publication c))) :: Int)]

budgetAnswers :: [(String, Value)]
budgetAnswers =
  [ ("legacy-unmarked-slow",     answer (slow Nothing))
  , ("legacy-slow",              answer (slow (Just Legacy)))
  , ("advisory-slow",            answer (slow (Just Advisory)))
  , ("hard-slow",                answer (slow (Just Hard)))
  , ("legacy-fast",              answer (fast (Just Legacy)))
  , ("advisory-fast",            answer (fast (Just Advisory)))
  , ("hard-fast",                answer (fast (Just Hard)))
  , ("table-advisory-slow",      answer (table Nothing (Just Advisory)))
  , ("table-hard-gate-advisory", answer (table (Just Advisory) (Just Hard)))
  , ("table-advisory-gate-legacy", answer (table (Just Legacy) (Just Advisory)))
  , ("advisory-request",         answer ((slow (Just Advisory)) { Case.verdict = ChangesRequested }))
  , ("legacy-request",           answer ((slow (Just Legacy)) { Case.verdict = ChangesRequested }))
  , ("advisory-fail",            answer ((slow (Just Advisory)) { Case.result = GateFail, Case.gateMode = S.EvidenceFailing }))
  , ("advisory-timeout",         answer ((slow (Just Advisory)) { Case.result = GateFail, Case.gateMode = S.EvidenceFailing }))
  , ("advisory-unmeasured",      answer ((slow (Just Advisory)) { Case.timing = RunUnmeasured }))
  , ("advisory-witness-empty",   answer ((slow (Just Advisory)) { Case.witnesses = ["none ()"] }))
  , ("advisory-witness-excess",  answer ((slow (Just Advisory)) { Case.witnesses = ["a", "b", "c", "d"] }))
  , ("advisory-invariants-missing", answer ((slow (Just Advisory)) { Case.declarations = False }))
  , ("advisory-stale",           answer ((slow (Just Advisory)) { Case.gateMode = S.EvidenceOtherTree }))
  , ("hard-suspended",           answer ((slow (Just Hard)) { Case.suspensions = [suspension] }))
  , ("legacy-suspended",         answer ((slow (Just Legacy)) { Case.suspensions = [suspension] }))
  , ("advisory-suspended",       answer ((slow (Just Advisory)) { Case.suspensions = [suspension] }))
  , ("weaken-legacy-advisory",   answer (moved (Just Legacy) (Just Advisory)))
  , ("weaken-unmarked-advisory", answer (moved Nothing (Just Advisory)))
  , ("weaken-hard-advisory",     answer (moved (Just Hard) (Just Advisory)))
  , ("tighten-advisory-hard",    answer (moved (Just Advisory) (Just Hard)))
  , ("unmark-advisory",          answer (moved (Just Advisory) Nothing))
  , ("weaken-table-hard-advisory", answer ((slow Nothing) { Case.layers = [budgeted Nothing (Just Hard), budgeted Nothing (Just Advisory)] }))
  , ("advisory-integrate",       integrated (slow (Just Advisory)))
  , ("publication-advisory-slow", published (slow (Just Advisory)))
  , ("publication-advisory-only-slow", published (slow (Just Advisory)))
  , ("publication-legacy-slow",  published (slow (Just Legacy)))
  , ("publication-hard-slow",    published (slow (Just Hard)))
  , ("publication-advisory-fast", published (fast (Just Advisory)))
  ]
