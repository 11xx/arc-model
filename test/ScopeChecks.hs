{-# LANGUAGE OverloadedStrings #-}
-- | Named model answers shared with the C46-C50 sandbox replay.
module ScopeChecks ( scopeChecks, scopeAnswers, stackedAnswers ) where

import Arc.Model
import Arc.Model.Ledger.Patchset qualified as Patchset
import Arc.Model.Ledger.ProbeRun qualified as Probe
import Arc.Model.Ledger.Verdict qualified as Verdict
import Arc.Model.Observations qualified as Observations
import Arc.Model.Review qualified as Review
import Arc.Model.Scope qualified as Scope
import Arc.Model.State qualified as State
import Generators ( Built(..), build )
import Render
import Scenario qualified as S

import Data.Map.Strict qualified as Map
import Data.Set qualified as Set


-- C23. Map the displayed first blocker, retaining a sentinel for an
-- unexpected refusal so it cannot masquerade as an expected one.
code :: Decision -> Int
code (Permitted _) = 0
code (Refused refusal) = case refusal of
  RefusedBlockingFindings {} -> 2
  RefusedVerdictStands {} -> 3
  RefusedStaleApproval {} -> 3
  RefusedNoApproval -> 3
  RefusedGates {} -> 5
  RefusedAcceptanceProbes {} -> 12
  RefusedLandsWith {} -> 19
  RefusedSiblingsUnchanged {} -> 22
  RefusedSiblingsExcluded {} -> 24
  RefusedItemsUnproved {} -> 23
  RefusedHoldActive {} -> 4
  _ -> -1

judge :: Built -> ReviewContext -> Decision
judge b context = decide (b.observation { Observations.review = context }) b.state

request :: S.Scenario
request = S.defaultScenario
  { S.verdict = ChangesRequested, S.blockingFinding = True, S.resolveFinding = True }

one, two, approved, carry :: Built
one = build request
two = build request { S.patchsets = 2, S.verdictOnFirst = True }
approved = build S.defaultScenario
carry = build S.defaultScenario { S.patchsets = 2, S.verdictOnFirst = True }

contextFor :: Built -> Resolution -> ReviewContext
contextFor b disposition = ordinaryReview
  { Review.destination = Just 1
  , Review.linked = [ (v.event, [FindingId 1]) | Just v <- [governingVerdict b.state] ]
  , Review.resolutions = [ (d.event, disposition) | d <- b.state.dispositions ]
  }

deferred :: ReviewContext
deferred = (contextFor one (Deferred Local True "followup" True (Just "bounded exposure")))
  { Review.dataSafety = [FindingId 1] }

remote :: Bool -> ReviewContext
remote trusted = (contextFor one Resolved)
  { Review.origins = [ (event, ImportedReview True trusted)
                     | event <- map (.event) one.state.verdicts <> map (.event) one.state.dispositions ] }

repair :: Repair
repair = Repair "rev1" "rev2" "base" "base" ["rev2"] (Just ["safe"]) (Just [("safe", TextChange 1 1)]) []

fixing :: Repair -> ReviewContext
fixing r = (contextFor two (Fixed "rev2" True False True)) { Review.repair = Just r }

edit :: Edit
edit = Map.singleton "safe" (Nothing, Just ("blob", "100644"))

proof :: ReplayProof
proof = ReplayProof "rev1" "rev2" "base" "new" edit edit False Direct OntoTarget

replayed :: ReplayProof -> ReviewContext
replayed p = ordinaryReview { Review.replayProof = Just p }

brief :: SiblingBrief
brief = SiblingBrief Local True
  [ ("src", Changed), ("src/peer", Unaffected "reserved"), ("src/peer/ok", Changed) ]

scope :: [SiblingBrief] -> ReviewContext
scope history = ordinaryReview
  { Review.contracts = history, Review.ownPaths = Just ["src/edit", "src/peer/ok", "src/peer/other"] }

a, bPeer :: Member
a = Member "left" "one"
bPeer = Member "right" "two"

left, right :: LandingGroup Refusal
left = LandingGroup "left" [("one", [(bPeer, PartnerOpen)])] (Right ()) True
right = LandingGroup "right" [("two", [(a, PartnerOpen)])] (Right ()) True

probeCode :: BaselineEvidence -> Int
probeCode evidence = code (decide b.observation (b.state { State.probeRuns = map project b.state.probeRuns }))
  where
    b = build S.defaultScenario { S.probe = S.ProbeDischarged }
    project run
      | run.phase == Baseline = run { Probe.result = baselineResult evidence run.result }
      | otherwise = run

shipped :: ChangeState
shipped = ship deferred

ship :: ReviewContext -> ChangeState
ship context = case execute (one.observation { Observations.review = context }) one.state one.decision of
  Right plan -> recordIntegration (EventId 30) plan one.state
  Left _ -> one.state

afterResolution, audited :: ChangeState
afterResolution = shipped { State.dispositions = shipped.dispositions <> [Disposition (EventId 31) (FindingId 1) True] }
audited = afterResolution { State.audits = [Audit (EventId 32) "rev1" Approved "auditor" False [] Nothing Set.empty Nothing] }

scopeAnswers :: [(String, Int)]
scopeAnswers = [ (name, actual) | (name, _, actual) <- examples ]

examples :: [(String, Int, Int)]
examples =
  [ ("safety-block", 2, answer one noReason)
  , ("deferred", 0, answer one deferred)
  , ("debt", 1, owed shipped)
  , ("after-resolution", 1, owed afterResolution)
  , ("after-audit", 0, owed audited)
  , ("ordinary", 3, answer one noElection)
  , ("routing-only", 3, answer one noElection { Review.override = Just (Local, After 1) })
  , ("repeated", 3, answer repeated (second repeated))
  , ("count", 1, fromIntegral (completedRounds (second repeated) repeated.state))
  , ("distinct", 0, answer distinct (second distinct))
  , ("unlimited", 3, answer distinct (second distinct) { Review.override = Just (Local, Unlimited) })
  , ("threshold-before", 3, answer one (second one))
  , ("threshold-after", 0, answer one (second one) { Review.override = Just (Local, After 1) })
  , ("threshold-raised", 3, answer one (second one) { Review.override = Just (Local, After 3) })
  , ("explicit-cap", 0, answer two (limited 1) { Review.opening = Just (Limits Local Nothing (Just 2)) })
  , ("facts-cap", 3, answer two (limited 1) { Review.opening = Just (Limits FactsOnly Nothing (Just 2)) })
  , ("waiver-cap", 0, answer two (limited 1) { Review.opening = Just (Limits WithWaiver Nothing (Just 2)) })
  , ("policy-cap", 3, answer two (limited 1))
  , ("unrelated", 3, answer two (fixing repair { Review.commits = ["extra", "rev2"] }))
  , ("at-limit", 0, answer two (limited 2))
  , ("over-limit", 3, answer two (limited 1))
  , ("binary", 0, answer two (fixing (path "new" BinaryChange)) { Review.linePolicies = [1] })
  , ("external", 3, answer external (fixing repair))
  , ("advisory", 3, answer two (fixing (path "peer" (TextChange 1 0)))
      { Review.contracts = [SiblingBrief Local False [("peer", Unaffected "reserved")]] })
  , ("danger-path", 3, answer two (fixing (path "sensitive/file" (TextChange 1 0))
      { Review.dangerPaths = ["sensitive/file"] }))
  , ("excluded", 24, answer approved (scope [brief]))
  , ("relaxed", 0, answer approved (relax Local))
  , ("destination-gate", 5, answer staleGate (replayed proof))
  , ("replay", 0, answer carry (replayed proof))
  , ("fallback", 0, answer carry (replayed proof { Review.method = Fallback [edit] [edit] }))
  , ("composed", 0, answer carry (replayed proof { Review.method = Composed }))
  , ("patch-id", 0, answer resolved (contextFor resolved (Fixed "original" False True True)))
  , ("reverted", 2, answer resolved (contextFor resolved (Fixed "original" False True False)))
  , ("commitless", 0, answer resolved (contextFor resolved Resolved))
  , ("zero", 12, probeCode (BaselineEvidence True False True False False))
  , ("compile", 12, probeCode (BaselineEvidence False False True True False))
  , ("custom", 0, probeCode (BaselineEvidence False False True False False))
  , ("solo", 19, answer approved ordinaryReview { Review.partners = [(bPeer, PartnerOpen)] })
  , ("reverse", 19, answer approved ordinaryReview { Review.partners = [(a, PartnerOpen)] })
  , ("preflight", 3, case coordinateLanding False [left, right { Scope.preflight = localCheck }] of
       LocalRefusal "right" refusal -> code (Refused refusal)
       _ -> -1)
  , ("coordinated", 0, if coordinateLanding False [left, right] == Landed ["left", "right"] then 0 else -1)
  , ("trusted", 0, answer one (remote True))
  , ("untrusted", 2, answer one (remote False))
  , ("trusted-count", 1, fromIntegral (completedRounds (remote True) one.state))
  , ("untrusted-count", 0, fromIntegral (completedRounds (remote False) one.state))
  , ("facts", 24, answer approved (relax FactsOnly))
  , ("waiver", 0, answer approved (relax WithWaiver))
  ]
  where
    localCheck = case (build S.defaultScenario { S.reviewer = Nothing }).decision of
      Permitted _ -> Right ()
      Refused refusal -> Left refusal
    answer built context = code (judge built context)
    owed st = fromEnum (findingsDeferred st == Just (EventId 30, Nothing))
    noReason = (contextFor one (Deferred Local True "followup" True Nothing)) { Review.dataSafety = [FindingId 1] }
    noElection = (contextFor one Resolved) { Review.destination = Nothing }
    repeated = build request { S.priorVerdicts = [(1, S.ActorIndependent, ChangesRequested)] }
    distinct = build request { S.patchsets = 2, S.priorVerdicts = [(1, S.ActorIndependent, ChangesRequested)] }
    second built = (contextFor built Resolved) { Review.destination = Just 2 }
    limited n = (fixing repair) { Review.linePolicies = [n] }
    path p change = repair { Review.fixDiff = Just [(p, change)] }
    external = two { state = two.state { State.externalVerdicts =
      [ExternalVerdict (EventId 50) "rev1" ExternalChangesRequested "upstream"] } }
    relax admission = scope [brief, SiblingBrief admission False []]
    staleGate = build S.defaultScenario { S.patchsets = 2, S.verdictOnFirst = True, S.gateMode = S.EvidenceOtherTree }
    resolved = build S.defaultScenario { S.blockingFinding = True, S.resolveFinding = True }

-- | C48. Named answers shared with the stacked-replay witness: an identical
-- edit replayed onto an open parent change carries no approval, beside the
-- same edit replayed onto the target and a fresh read of the stacked head.
stackedAnswers :: [(String, Int)]
stackedAnswers = [ (name, actual) | (name, _, actual) <- stacked ]

stacked :: [(String, Int, Int)]
stacked =
  [ ("target-identical", 0, code (judge carry (replayed proof)))
  , ("stacked-identical", 3, code (judge carry (replayed proof { Review.onto = OntoParent })))
  , ("stacked-fallback", 3, code (judge carry (replayed proof
      { Review.onto = OntoParent, Review.method = Fallback [edit] [edit] })))
  , ("stacked-reviewed", 0, code (judge approvedLatest ordinaryReview))
  ]
  where
    approvedLatest = build S.defaultScenario { S.patchsets = 2 }

scopeChecks :: [Check]
scopeChecks = [ expectEq ("scope/" <> name) expected actual | (name, expected, actual) <- examples ] <>
  [ expectEq ("scope/stacked " <> name) expected actual | (name, expected, actual) <- stacked ] <>
  [ expectEq "scope/no pre-closure debt" Nothing (findingsDeferred one.state)
  , expectEq "scope/audit witness" (Just (EventId 30, Just (EventId 32))) (findingsDeferred audited)
  , expectEq "scope/frozen triage" (historicalAuthorization shipped) (historicalAuthorization audited)
  , expectEq "scope/deferral is no approval" False (coverageAfterIntegration shipped).approved
  , expectEq "scope/deferral without election" 3 (code (judge one deferred { Review.destination = Nothing }))
  , expectEq "scope/held final round" 4 (code (judge held deferred))
  , expectRefusedWith "scope/contested request" "contested-verdict" (judge contested deferred)
  , expectEq "scope/supersession" 0 (code (judge superseded deferred))
  , expectEq "scope/changed repair brief" 3 (code (judge (newBrief two) (fixing repair)))
  , expectEq "scope/changed replay brief" 3 (code (judge (newBrief carry) (replayed proof)))
  , expectEq "scope/empty edit cannot carry" 3 (code (judge carry
      (replayed proof { Review.oldEdit = Map.empty, Review.newEdit = Map.empty })))
  , expectEq "scope/provisional approval cannot carry" 3 (code (judge
      (build S.defaultScenario { S.patchsets = 2, S.verdictOnFirst = True, S.provisional = True }) (replayed proof)))
  , expectEq "scope/source refusal prevents carry" 3 (code (judge (external "rev1" carry) (replayed proof)))
  , expectPermittedWith "scope/source refusal allows fresh debt" (AuthorizedByWaiver (DebtId 1))
      (judge (external "rev1" withDebt) (replayed proof))
  , expectRefusedWith "scope/destination refusal bars fresh debt" "external-verdict-stands"
      (judge (external "rev2" withDebt) (replayed proof))
  , expectEq "scope/remote approval cannot carry" 3 (code (judge carry (replayed proof)
      { Review.origins = [ (v.event, ImportedReview True True) | v <- carry.state.verdicts ] }))
  , case governingVerdict carry.state of
      Nothing -> failCheck "scope/both replay bases" "missing source verdict"
      Just source -> expectPermittedWith "scope/both replay bases"
        (ReplayedIdentical source.event "base" "new") (judge carry (replayed proof))
  , expectEq "scope/resolution-only closure also owes review" (Just (EventId 30, Nothing))
      (findingsDeferred (ship (contextFor one Resolved)))
  , expectEq "scope/missing disposition evidence" 3 (code (judge one deferred { Review.resolutions = [] }))
  , expectEq "scope/revoked release reopens" 2 (code (judge reopened ordinaryReview))
  , expectEq "scope/untrusted brief cannot reopen an exclusion" 3
      (code (judge two (fixing repair)
        { Review.contracts = [SiblingBrief Local False [("safe", Unaffected "reserve")], SiblingBrief FactsOnly False []] }))
  , expectEq "scope/unrelated peer in one-way graph" PreflightRefused
      (coordinateLanding False [left, right { Scope.members = [("two", [])] }])
  , expectEq "scope/transitive missing local partner" PreflightRefused
      (coordinateLanding False [left, right { Scope.members = [("two", [(a, PartnerOpen), (Member "right" "three", PartnerOpen)])] }])
  , expectEq "scope/no linked finding" 3 (code (judge one deferred { Review.linked = [] }))
  , expectEq "scope/other release" 3 (code (judge one (contextFor one OtherRelease)))
  , expectEq "scope/review input only" 3 (code (judge one (contextFor one Resolved)
      { Review.origins = [ (v.event, ImportedReview False True) | v <- one.state.verdicts ] }))
  , expectEq "scope/waiver never grants trust" 0 (completedRounds (remote False) one.state)
  , expectEq "scope/no waiver for relaxation" 3 (code (judge two (fixing repair)
      { Review.opening = Just (Limits FactsOnly Nothing (Just 9)), Review.linePolicies = [1] }))
  , expectEq "scope/same declared danger path" 0 (code (judge two (fixing repair { Review.dangerPaths = ["safe"] })))
  , expectEq "scope/no default line limit" 0 (code (judge two (fixing repair
      { Review.fixDiff = Just [("new", TextChange 50000 50000)] })))
  , expectEq "scope/binary path guard" 3 (code (judge two (fixing repair
      { Review.fixDiff = Just [("peer", BinaryChange)] })
      { Review.contracts = [SiblingBrief Local False [("peer", DeferredTo "plan:item")]] }))
  , expectEq "scope/integrated partner" [] (blockingPartners [(a, Integrated)])
  , expectEq "scope/default brake" (After 2, Unlimited) (roundLimits ordinaryReview)
  , expectEq "scope/priority" (After 3, After 3) (roundLimits layered)
  , expectEq "scope/line priority" (Just 7) (lineLimit layered)
  , expectEq "scope/strict destination" (Just 2) (lineLimit layered { Review.plan = Nothing, Review.milestone = Nothing })
  , expectEq "scope/unknown diff" 22 (code (judge approved (scope [brief]) { Review.ownPaths = Nothing }))
  , expectEq "scope/carried unknown" 24 (code (judge approved (scope [brief, SiblingBrief FactsOnly False []])
      { Review.ownPaths = Nothing }))
  , expectEq "scope/prefix boundaries" ["src2"] (siblings [brief] (Just ["src2", "src/peer/ok"])).undeclared
  , expectEq "scope/disjoint prefix" [] (siblings [brief] (Just ["src/peer/ok"])).excludedTouched
  , expectEq "scope/legacy conflict" ["p"] (siblings [SiblingBrief Local True
      [("p", Changed), ("p", Unaffected "legacy")]] (Just ["p"])).conflicts
  , expectEq "scope/priority of blockers" [12,22,24,23,4] priority
  , expectEq "scope/missing partner" PreflightRefused (coordinateLanding False [left])
  , expectEq "scope/noncontiguous" PreflightRefused (coordinateLanding True [left, right, left])
  , expectEq "scope/preview" (Preview ["left","right"]) (coordinateLanding True [left,right])
  , expectEq "scope/install failure" (Partial ["left"] "right") (coordinateLanding False [left,right { Scope.installs = False }])
  , expectEq "scope/executed failure" GateFail (baselineResult (BaselineEvidence True True True True True) GateFail)
  ] <>
  [ expectEq ("scope/partner " <> show partner) [a] (blockingPartners [(a, partner)])
  | partner <- [PartnerOpen, Abandoned, SupersededPartner, Missing, Unreachable] ] <>
  [ expectEq ("scope/repair " <> show r) 3 (code (judge two (fixing r)))
  | r <- [ repair { Review.commits = ["rev2", "extra"] }, repair { Review.latestBase = "other" }
         , repair { Review.reviewedPaths = Nothing }, repair { Review.fixDiff = Nothing } ] ] <>
  [ expectEq ("scope/replay " <> show p) 3 (code (judge carry (replayed p)))
  | p <- [ proof { Review.method = ContinuedOutside }, proof { Review.overridden = True }
         , proof { Review.newEdit = Map.singleton "safe" (Nothing, Just ("blob", "100755")) }
         , proof { Review.method = Fallback [edit, Map.empty] [Map.empty, edit] } ] ] <>
  [ expectEq ("scope/invalid deferral " <> show d) 2 (code (judge one (contextFor one d)))
  | d <- [ Deferred FactsOnly True "todo" True Nothing, Deferred Local False "todo" True Nothing
         , Deferred Local True "todo" False Nothing, Deferred Local True " " True Nothing ] ]
  where
    external rev built = built { state = built.state { State.externalVerdicts =
      [ExternalVerdict (EventId 75) rev ExternalChangesRequested "upstream"] } }
    withDebt = build S.defaultScenario { S.patchsets = 2, S.verdictOnFirst = True, S.debts = [(2, Nothing)] }
    held = one { state = one.state { State.holds = Set.singleton (HoldId 1) } }
    reopened = one { state = one.state { State.dispositions =
      one.state.dispositions <> [Disposition (EventId 50) (FindingId 1) False] } }
    contested = one { state = one.state { State.verdicts =
      one.state.verdicts <> [ v { Verdict.event = EventId 50 } | v <- one.state.verdicts ] } }
    superseded = build request { S.verdict = Approved, S.priorVerdicts = [(1, S.ActorIndependent, ChangesRequested)] }
    newBrief built = built { state = built.state { State.patchsets =
      [ if p.ordinal == 2 then p { Patchset.brief = Just (EventId 90) } else p | p <- built.state.patchsets ] } }
    layered = ordinaryReview
      { Review.opening = Just (Limits FactsOnly (Just (After 1)) (Just 9))
      , Review.plan = Just (Limits WithWaiver (Just (After 3)) (Just 7))
      , Review.milestone = Just (Limits Local (Just (After 4)) (Just 8))
      , Review.destination = Just 5, Review.linePolicies = [2, 6], Review.override = Just (FactsOnly, Unlimited) }
    b = build S.defaultScenario { S.probe = S.ProbeBaselinePassed }
    bad = (scope [brief]) { Review.ownPaths = Just ["src/peer/other"], Review.unproved = ["item"] }
    priority = map (code . Refused) (refusals (b.observation { Observations.review = bad })
      (b.state { State.holds = Set.singleton (HoldId 1) }))
