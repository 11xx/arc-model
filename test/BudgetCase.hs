-- | One sealed budget replay history, as the model reads it.
module BudgetCase ( Case(..) ) where

import Arc.Model
import Scenario qualified as S


-- | What one replay history needs from the model.
data Case = Case
  { verdict      :: !VerdictKind
  , gateMode     :: !S.GateMode
  , result       :: !GateResult
  , timing       :: !BudgetRunTiming
  , layers       :: ![LayerBudgetMode]
  , witnesses    :: ![String]
  , declarations :: !Bool              -- ^ The gate's declaration reads (C45: an unreadable invariant list does not).
  , suspensions  :: ![BudgetSuspension]
  }
