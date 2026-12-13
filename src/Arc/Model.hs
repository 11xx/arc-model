{- | An independent semantic model of arc's authorization.

This package characterizes the semantics of an existing arc revision. It
is not a port of the Rust implementation, and it is not a production
dependency: nothing in the Rust build or its gates reads it.

The proposed candidate\/evaluation\/selection protocol is out of scope.
The single-slot waiver query this model reproduces and a multi-obligation
representation are different semantics, and this package does not claim
differential compatibility with either.
-}
module Arc.Model
    ( module Arc.Model.Identifiers
    , module Arc.Model.Observed
    , module Arc.Model.DebtDeclaration
    , module Arc.Model.Declaration
    , module Arc.Model.Gate
    , module Arc.Model.GatePlan
    , module Arc.Model.Policy
    , module Arc.Model.Observations
    , module Arc.Model.Ledger
    , module Arc.Model.Probe
    , module Arc.Model.Review
    , module Arc.Model.Rewrite
    , module Arc.Model.Scope
    , module Arc.Model.State
    , module Arc.Model.Basis
    , module Arc.Model.Budget
    , module Arc.Model.Decision
    , module Arc.Model.Coverage
    , module Arc.Model.Discharge
    , comparisonRevision
    ) where

import Arc.Model.Basis
import Arc.Model.Budget
import Arc.Model.Coverage
import Arc.Model.Decision
import Arc.Model.DebtDeclaration
import Arc.Model.Declaration
import Arc.Model.Discharge
import Arc.Model.Gate
import Arc.Model.GatePlan
import Arc.Model.Identifiers
import Arc.Model.Ledger
import Arc.Model.Observations
import Arc.Model.Observed
import Arc.Model.Policy
import Arc.Model.Probe
import Arc.Model.Review
import Arc.Model.Rewrite
import Arc.Model.Scope
import Arc.Model.State


{- | The arc source revision whose authorization semantics this model
characterizes. The model describes behaviour, not a commit graph: a
revision is pinned so a reader can compare against a fixed implementation
rather than a moving branch. Historical executable build revisions and
digests are recorded separately in @REPORT.md@.
-}
comparisonRevision :: String
comparisonRevision = "f8aa514db2a8b843178954ab636cb373c9d613bc"
