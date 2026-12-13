{- | Gate budget modes, suspensions, seed eligibility, and enforcement-key rules.

Budget timing, perf counters, and system clocks stay outside this pure
module: callers supply observed instants, declaration health, declared budget
modes, and raw timing classifications, and this module answers the pure
authorization rules of C31, C32, and C33.
-}
module Arc.Model.Budget
    ( Instant(..)
    , DurationMs(..)
    , maxSuspensionDurationMs
    , SuspensionId(..)
    , SuspensionOrigin(..)
    , BudgetSuspension(..)
    , SuspensionRefusal(..)
    , admitSuspension
    , resumeSuspensions
    , suspensionCovers
    , BudgetMode(..)
    , LayerBudgetMode(..)
    , layerBudgetMode
    , effectiveBudgetMode
    , surfaceBudgetMode
    , BudgetDeclarationHealth(..)
    , BudgetRunTiming(..)
    , BudgetRefusal(..)
    , BudgetJudgment(..)
    , budgetAccepts
    , judgeGateBudget
    , RunRecord(..)
    , eligibleAsWorkReference
    , eligibleAsRaiseEvidence
    , eligibleAsBasePassSeed
    , BudgetTable(..)
    , budgetTableEnforces
    ) where

import Arc.Model.Declaration ( GateEvent(..), GateResult(..) )
import Arc.Model.Identifiers ( ActorId, GateName )
import Arc.Model.Observed ( newest )

import Data.Char ( isSpace )
import Data.List.NonEmpty ( nonEmpty )
import Data.Maybe ( fromMaybe, isNothing, mapMaybe )
import Data.Set ( Set )
import Data.Set qualified as Set


-- | An abstract instant in whole milliseconds; no system clock is read.
newtype Instant = Instant Int
  deriving stock (Eq, Ord, Show)

-- | A duration in whole milliseconds.
newtype DurationMs = DurationMs Int
  deriving stock (Eq, Ord, Show)

-- C31
-- | A budget suspension ends at most 24 hours after it starts.
maxSuspensionDurationMs :: DurationMs
maxSuspensionDurationMs = DurationMs (24 * 60 * 60 * 1000)

newtype SuspensionId = SuspensionId Int
  deriving stock (Eq, Ord, Show)

-- | Whether a suspension belongs to the judging ledger or arrived from
-- another store. A store honours only its own suspensions.
data SuspensionOrigin = LocalLedger
                      | ImportedLedger
  deriving stock (Eq, Ord, Show)

-- | A recorded budget suspension on a ledger.
data BudgetSuspension = BudgetSuspension
  { suspensionId :: !SuspensionId
  , origin       :: !SuspensionOrigin
  , actor        :: !ActorId
  , reason       :: !String
  , startedAt    :: !Instant
  , endsAt       :: !Instant
  , gates        :: !(Set GateName)    -- ^ Empty covers every gate.
  , resumedAt    :: !(Maybe Instant)   -- ^ Set when @arc gates resume@ ended it early.
  }
  deriving stock (Eq, Ord, Show)

-- | Why a budget suspension declaration is refused.
data SuspensionRefusal = SuspensionNotLocal
                       | SuspensionEmptyReason
                       | SuspensionNonPositiveWindow
                       | SuspensionExceedsMaxDuration
  deriving stock (Eq, Ord, Show)

-- C31
-- | Validate a budget suspension before recording: local ledger, nonempty
-- reason, positive window, and at most 24 hours long.
admitSuspension :: BudgetSuspension -> Either SuspensionRefusal BudgetSuspension
admitSuspension suspension
  | suspension.origin /= LocalLedger               = Left SuspensionNotLocal
  | all isSpace suspension.reason                  = Left SuspensionEmptyReason
  | endMs <= startMs                               = Left SuspensionNonPositiveWindow
  | endMs - startMs > maxMs                        = Left SuspensionExceedsMaxDuration
  | otherwise                                      = Right suspension
  where
    Instant startMs    = suspension.startedAt
    Instant endMs      = suspension.endsAt
    DurationMs maxMs   = maxSuspensionDurationMs

-- C31
-- | End every local budget suspension in force at the given instant.
resumeSuspensions :: Instant -> [BudgetSuspension] -> [BudgetSuspension]
resumeSuspensions now = map resumeOne
  where
    resumeOne suspension
      | suspension.origin == LocalLedger
      , suspension.startedAt <= now
      , now < suspension.endsAt
      , isNothing suspension.resumedAt
        = suspension { resumedAt = Just now }
      | otherwise = suspension

-- C31
-- | Whether a suspension is in force on the judging ledger at @now@ and
-- covers @gate@.
suspensionCovers :: Instant -> GateName -> BudgetSuspension -> Bool
suspensionCovers now gate suspension
  =  suspension.origin == LocalLedger
  && suspension.startedAt <= now
  && now < suspension.endsAt
  && maybe True (now <) suspension.resumedAt
  && (Set.null suspension.gates || Set.member gate suspension.gates)

-- C31
-- | How an over-budget measured pass is treated, ordered by strictness:
-- @'Advisory' < 'Legacy' < 'Hard'@.
data BudgetMode = Advisory
                | Legacy
                | Hard
  deriving stock (Eq, Ord, Show, Enum, Bounded)

-- | The mode keys one applicable declaration layer sets for a gate: the
-- gate's own @budget_mode@ and the layer's @[budget] mode@, beside whether
-- the layer budgets the gate at all.
data LayerBudgetMode = LayerBudgetMode
  { budgetsGate :: !Bool
  , gateMode    :: !(Maybe BudgetMode)
  , tableMode   :: !(Maybe BudgetMode)
  }
  deriving stock (Eq, Ord, Show)

-- C31
{- | The mode one layer contributes, if any. A layer that budgets the gate
contributes the strictest mode key it sets, or 'Legacy' when it sets none:
an unmarked budgeted gate stays legacy. A layer that does not budget the
gate contributes only a @[budget] mode@ it declares.
-}
layerBudgetMode :: LayerBudgetMode -> Maybe BudgetMode
layerBudgetMode layer
  | layer.budgetsGate = Just (fromMaybe Legacy declared)
  | otherwise         = layer.tableMode
  where
    declared = max layer.gateMode layer.tableMode

-- C31
{- | The effective mode across every applicable destination, change-head,
operator, staging and landing-member layer: the strictest any of them
contributes, so a proposing layer cannot weaken another. With no
contribution the gate is unmarked and stays 'Legacy'.
-}
effectiveBudgetMode :: [LayerBudgetMode] -> BudgetMode
effectiveBudgetMode = maybe Legacy maximum . nonEmpty . mapMaybe layerBudgetMode

-- C31, C30
-- | The mode a surface judges with: publication resolves 'Advisory' to
-- 'Legacy'; 'Hard' and 'Legacy' are unchanged everywhere.
surfaceBudgetMode :: GateEvent -> BudgetMode -> BudgetMode
surfaceBudgetMode Publication Advisory = Legacy
surfaceBudgetMode _           mode     = mode

-- | Declaration-level budget health. None of these errors can be lifted by
-- a budget suspension.
data BudgetDeclarationHealth = BudgetDeclarationValid
                             | BudgetMissingRequiredGate GateName
                             | BudgetExcessiveTotal
                             | BudgetOverOperatorCeiling
  deriving stock (Eq, Ord, Show)

-- | How a run's command time relates to the budget in force, apart from any
-- suspension.
data BudgetRunTiming = RunWithinBudget
                     | RunOverBudget
                     | RunUnmeasured
                     | RunBusyHostExcused
  deriving stock (Eq, Ord, Show)

-- | Why the budget judge refuses a gate run.
data BudgetRefusal = BudgetRefusedDeclaration BudgetDeclarationHealth
                   | BudgetRefusedGateOutcome GateResult
                   | BudgetRefusedUnmeasured
                   | BudgetRefusedOverBudget
  deriving stock (Eq, Ord, Show)

-- | The budget judge's answer for one gate run at the moment of judgment.
data BudgetJudgment = BudgetAccepted
                    | BudgetExcused
                    | BudgetSuspended SuspensionId
                    | BudgetAdvisoryOverrun
                    | BudgetRefused BudgetRefusal
  deriving stock (Eq, Ord, Show)

-- | Whether a judgment lets the run answer its gate.
budgetAccepts :: BudgetJudgment -> Bool
budgetAccepts (BudgetRefused _) = False
budgetAccepts _accepted         = True

-- | What the ledger recorded about the conditions of a run beside its
-- timing: nothing further, a suspension in force for it, or acceptance as
-- an advisory overrun.
data RunRecord = RecordedPlain
               | RecordedUnderSuspension
               | RecordedAdvisoryOverrun
  deriving stock (Eq, Ord, Show)

-- C31
{- | Judge one gate run against its declaration health, raw outcome, timing,
effective budget mode, and the judging ledger's suspensions at @now@.

The surface mode decides an overrun: publication resolves 'Advisory' to
'Legacy'. 'Hard' refuses every overrun, including a busy-host excuse or a
suspension. 'Legacy' accepts one only through a busy-host excuse or, for
integration, a local suspension in force at the moment of judgment.
'Advisory' accepts a completed measured integration pass as an advisory
overrun when neither of those already accepts it. Failing or not-admitted
gates (timeouts among the failures), unmeasured runs and declaration-level
budget errors refuse under every mode.
-}
judgeGateBudget
  :: GateEvent
  -> BudgetMode
  -> GateName
  -> GateResult
  -> BudgetDeclarationHealth
  -> BudgetRunTiming
  -> Instant
  -> [BudgetSuspension]
  -> BudgetJudgment
judgeGateBudget operation declared gate result declarationHealth timing now suspensions
  | declarationHealth /= BudgetDeclarationValid = BudgetRefused (BudgetRefusedDeclaration declarationHealth)
  | result /= GatePass                          = BudgetRefused (BudgetRefusedGateOutcome result)
  | otherwise = case timing of
      RunWithinBudget    -> BudgetAccepted
      RunUnmeasured      -> BudgetRefused BudgetRefusedUnmeasured
      RunBusyHostExcused
        | mode == Hard   -> BudgetRefused BudgetRefusedOverBudget
        | otherwise      -> BudgetExcused
      RunOverBudget -> case (mode, suspended) of
        (Hard, _)            -> BudgetRefused BudgetRefusedOverBudget
        (_, Just active)     -> BudgetSuspended active.suspensionId
        (Advisory, Nothing)  -> BudgetAdvisoryOverrun
        (Legacy, Nothing)    -> BudgetRefused BudgetRefusedOverBudget
  where
    mode      = surfaceBudgetMode operation declared
    suspended = case operation of
      Integration -> newest (filter (suspensionCovers now gate) suspensions)
      Publication -> Nothing

-- C31
-- | Whether a clean direct pass may serve as a busy-host work reference:
-- within budget, unexcused, and recorded plainly.
eligibleAsWorkReference :: GateResult -> BudgetRunTiming -> RunRecord -> Bool
eligibleAsWorkReference result timing record
  = result == GatePass && timing == RunWithinBudget && record == RecordedPlain

-- C32
{- | Whether a clean direct pass may establish need for a budget raise: over
the destination budget, unexcused, and recorded plainly, so neither a
suspended run nor an advisory overrun earns a raise.
-}
eligibleAsRaiseEvidence :: GateResult -> BudgetRunTiming -> RunRecord -> Bool
eligibleAsRaiseEvidence result timing record
  = result == GatePass && timing == RunOverBudget && record == RecordedPlain

-- C33
-- | Whether a clean direct pass may seed a cross-change base pass:
-- within budget, unexcused, and recorded plainly.
eligibleAsBasePassSeed :: GateResult -> BudgetRunTiming -> RunRecord -> Bool
eligibleAsBasePassSeed result timing record
  = result == GatePass && timing == RunWithinBudget && record == RecordedPlain

-- | Keys present in one @[budget]@ table declaration.
data BudgetTable = BudgetTable
  { hasLanding            :: !Bool
  , hasTotal              :: !Bool
  , hasNonDefaultRaise    :: !Bool
  , hasNonDefaultRaisePer :: !Bool
  , hasNonEmptyExclude    :: !Bool
  }
  deriving stock (Eq, Ord, Show)

-- C31
{- | Whether a @[budget]@ table enforces individual budgets on every required
integration gate. A table enforces when it has no @landing@ key (the empty
table included), or when beside @landing@ it sets @total@, @raise@,
@raise_per@, or @exclude@ to other than its default.
-}
budgetTableEnforces :: BudgetTable -> Bool
budgetTableEnforces table
  =  not table.hasLanding
  || table.hasTotal
  || table.hasNonDefaultRaise
  || table.hasNonDefaultRaisePer
  || table.hasNonEmptyExclude
