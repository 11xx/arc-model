{-# LANGUAGE OverloadedStrings #-}
-- | C5, C8, C9 and C51. Named answers for the sealed permission replay.
module PermissionChecks ( permissionChecks, permissionAnswers ) where

import Arc.Model
import Arc.Model.Ledger.Verdict qualified as Verdict
import Arc.Model.Observations qualified as Observations
import Arc.Model.Review qualified as Review
import Arc.Model.State qualified as State
import Generators ( Built(..), build )
import Render
import Scenario qualified as S

import Data.Map.Strict qualified as Map
import Data.Set qualified as Set


base :: Built
base = build S.defaultScenario { S.debts = [(1, Nothing)] }

parent, approval, refusal, other, resolution :: Verdict
parent = case base.state.verdicts of
  [v] -> v
  _   -> error "fixture needs one approval"
approval   = parent   { Verdict.event = EventId 41, Verdict.supersedes = [parent.event] }
refusal    = approval { Verdict.event = EventId 42, Verdict.kind = ChangesRequested }
other      = approval { Verdict.event = EventId 43 }
resolution = approval { Verdict.event = EventId 44, Verdict.supersedes = [approval.event, refusal.event] }

fork :: Verdict -> ChangeState
fork v = base.state { State.verdicts = [parent, approval, v] }

withoutDebt :: ChangeState -> ChangeState
withoutDebt state = state { State.debts = [] }

waived, unresolved, resolved :: ChangeState
waived     = base.state { State.verdicts = [] }
unresolved = base.state { State.verdicts = [parent { Verdict.kind = ChangesRequested }] }
resolved   = (fork refusal) { State.verdicts = [parent, approval, refusal, resolution] }

remote :: Verdict -> Observations
remote v = base.observation { Observations.review = ordinaryReview
  { Review.origins = [ (e, ImportedReview True True) | e <- [parent.event, approval.event, v.event] ] } }

roots :: Verdict -> ChangeState
roots v = (withoutDebt base.state)
  { State.verdicts = [ tip { Verdict.supersedes = [] } | tip <- [approval, v] ] }

-- | The replay's repositories declare no danger path and leave self-approval
-- permitted, so an external approval of the head can authorize alone (C9).
uniform :: Observations -> Observations
uniform observation = observation { Observations.policy = S.undeclaredDangerPolicy }

outside :: ChangeState -> ChangeState
outside state = state { State.externalVerdicts = [ExternalVerdict (EventId 99) "rev1" ExternalApproved "forge/1"] }

corroboration :: Verdict
corroboration = parent { Verdict.event = EventId 45, Verdict.relation = Corroborates, Verdict.supersedes = [parent.event] }

check :: ChangeState -> Decision
check = decide base.observation

code :: Decision -> Int
code (Permitted _) = 0
code (Refused reason) = case reason of
  RefusedContestedVerdict {}      -> 3
  RefusedVerdictStands {}         -> 3
  RefusedNoApproval               -> 3
  RefusedExternalVerdictStands {} -> 3
  RefusedHeadMoved {}             -> 3
  RefusedRewrite (StaleReview _)  -> 3
  RefusedStaleApproval {}         -> 3
  _                               -> -1

request :: DebtRequest
request = DebtRequest (Just (PatchsetId 1)) Nothing "read owed" "author" Nothing Nothing

planned :: Verdict -> Int
planned v = case planDeclaring (remote v) (withoutDebt (fork v)) request of
  Left _     -> -1
  Right plan -> code plan.decision

link :: RewriteAdmission -> Revision -> Revision -> Carry -> RewriteEvent
link grant old new carry = AssertMap grant (Map.singleton old (Successor new carry))

graph :: [(Int, RewriteEvent)] -> Either RewriteError RewriteGraph
graph events = rewriteGraph (Map.fromList [ (EventId n, e) | (n, e) <- events ])

valid :: [(Int, RewriteEvent)] -> RewriteGraph
valid = either (error . show) id . graph

local, imported, legacy, withdrawn, restored, ignored, cancelled, stale :: RewriteGraph
local     = valid [(1, assertion)]
imported  = valid [(1, received)]
legacy    = valid [(1, link HeldOnly "rev1" "new" RoleAddition)]
withdrawn = valid [(1, assertion), (2, withdrawal)]
restored  = valid [(1, assertion), (2, withdrawal), (3, assertion)]
ignored   = valid [(1, received), (2, WithdrawMap HeldOnly (EventId 1))]
cancelled = valid [(1, received), (2, WithdrawMap RewriteReceipt (EventId 1))]
stale     = valid [(1, link RecordedHere "rev1" "new" BreaksReview)]

assertion, received, withdrawal :: RewriteEvent
assertion  = link RecordedHere "rev1" "new" RoleAddition
received   = link RewriteReceipt "rev1" "new" RoleAddition
withdrawal = WithdrawMap RecordedHere (EventId 1)

rewritten :: RewriteGraph -> ChangeState -> Decision
rewritten maps = decide base.observation
  { Observations.head   = Observed "new"
  , Observations.review = ordinaryReview { Review.rewrites = maps }
  }

resolveCode :: RewriteGraph -> Int
resolveCode maps = case resolveRevision maps "rev1" of
  Just "new"  -> 0
  Just "rev1" -> 2
  Nothing     -> 3
  _           -> -1

examples :: [(String, Int, Int)]
examples =
  [ ("roots-approved", 3, code (decide (remote other) (roots other)))
  , ("roots-request-first", 3, code (decide (remote refusal) (roots refusal) { State.verdicts = reverse (roots refusal).verdicts }))
  , ("roots-request", 3, code (decide (remote refusal) (roots refusal)))
  , ("roots-request-external", 3, code (decide (uniform (remote refusal)) (outside (roots refusal))))
  , ("approved-fork", 3, code (decide (remote other) (withoutDebt (fork other))))
  , ("approved-plan", 0, planned other)
  , ("approved-debt", 0, code (decide (remote other) (fork other)))
  , ("request-fork", 3, code (decide (remote refusal) (withoutDebt (fork refusal))))
  , ("request-plan", 3, planned refusal)
  , ("request-execute", 3, case executeDeclaring (remote refusal) (withoutDebt (fork refusal)) request base.decision of
        Left reason -> code (Refused reason)
        Right _     -> 0)
  , ("request-debt", 3, code (decide (remote refusal) (fork refusal)))
  , ("request-superseded", 0, code (decide (remote refusal) resolved))
  , ("request-external", 3, code (decide (uniform (remote refusal)) (outside (withoutDebt (fork refusal)))))
  , ("approved-external", 3, code (decide (uniform (remote other)) (outside (withoutDebt (fork other)))))
  , ("corroborated", 0, code (check (withoutDebt base.state) { State.verdicts = [parent, corroboration] }))
  , ("external-alone", 0, code (decide (uniform base.observation) (outside (withoutDebt waived))))
  , ("comment-debt", 3, code (check unresolved { State.verdicts = [parent { Verdict.kind = CommentOnly }] }))
  , ("guard-decision", 3, code (check unresolved))
  , ("guard-superseded", 0, code (check unresolved { State.verdicts = unresolved.verdicts <> [approval] }))
  , ("local-resolve", 0, resolveCode local)
  , ("local-approval", 0, code (rewritten local (withoutDebt base.state)))
  , ("legacy-resolve", 2, resolveCode legacy)
  , ("legacy-reimport", 2, resolveCode legacy)
  , ("admitted-resolve", 0, resolveCode imported)
  , ("admitted-approval", 0, code (rewritten imported (withoutDebt base.state)))
  , ("withdrawn-resolve", 2, resolveCode withdrawn)
  , ("withdrawn-approval", 3, code (rewritten withdrawn (withoutDebt base.state)))
  , ("held-withdrawal", 0, resolveCode ignored)
  , ("imported-withdrawal", 2, resolveCode cancelled)
  , ("restored-resolve", 0, resolveCode restored)
  , ("restored-approval", 0, code (rewritten restored (withoutDebt base.state)))
  , ("role-waiver", 0, code (rewritten local waived))
  , ("stale-waiver", 3, code (rewritten stale waived))
  ]

permissionAnswers :: [(String, Int)]
permissionAnswers = [ (name, actual) | (name, _, actual) <- examples ]

permissionChecks :: [Check]
permissionChecks =
  [ expectEq ("permission/" <> name) wanted actual | (name, wanted, actual) <- examples ] <>
  [ expectPermittedWith "permission/waiver alone" (AuthorizedByWaiver (DebtId 1)) (check (fork other))
  , expectEq "permission/authorization veto" (Left contest)
      (authorizationFor base.observation.policy (fork refusal) ps)
  , expectEq "permission/standing contest" (ContestedReview [approval.event, refusal.event])
      (reviewObligation (fork refusal))
  , expectEq "permission/no second authority" (Just approval)
      (governingVerdict (fork other { Verdict.relation = Corroborates }))
  , expectEq "permission/partial replacement" [refusal, partial]
      (activeVerdicts resolved { State.verdicts = [approval, refusal, partial] })
  , expectEq "permission/complete replacement" [resolution] (activeVerdicts resolved)
  , expectEq "permission/request still counts" 1 (completedRounds ordinaryReview resolved)
  , expectEq "permission/execute checks new refusal" (Left contest)
      (executeDeclaring base.observation (withoutDebt (fork refusal)) request base.decision)
  , expectPermittedWith "permission/past request" (AuthorizedByWaiver (DebtId 1))
      (decide newer.observation newer.state { State.verdicts = (fork refusal).verdicts })
  , expectRefusedWith "permission/foreign cannot settle local" "contested-verdict"
      (decide (observing ordinaryReview { Review.origins = [(resolution.event, ImportedReview True True)] }) resolved)
  , expectPermittedWith "permission/untrusted request" (AuthorizedByVerdict approval.event)
      (decide (observing ordinaryReview { Review.origins =
        [(parent.event, ImportedReview True True), (approval.event, ImportedReview True True)
        , (refusal.event, ImportedReview True False)] }) (fork refusal))
  , expectRefusedWith "permission/debt input" "no-approval"
      (decide (observing ordinaryReview { Review.debtInputs = map (.event) waived.debts }) waived)
  , expectEq "permission/obligation survives filtering" (Just [DebtId 1])
      (case decide (observing ordinaryReview { Review.debtInputs = map (.event) base.state.debts }) base.state of
        Permitted basis -> Just basis.debts
        Refused _       -> Nothing)
  , expectPermittedWith "permission/corroboration is not authority" (AuthorizedByVerdict parent.event)
      (check (withoutDebt base.state) { State.verdicts = [parent, corroboration] })
  , expectPermittedWith "permission/external alone" (AuthorizedByExternalVerdict (EventId 99))
      (decide (uniform base.observation) (outside (withoutDebt waived)))
  , expectRefusedWith "permission/external beside request" "contested-verdict"
      (decide (uniform (remote refusal)) (outside (withoutDebt (fork refusal))))
  , expectRefusedWith "permission/external veto" "external-verdict-stands"
      (check (fork other) { State.externalVerdicts = [ExternalVerdict (EventId 99) "rev1" ExternalChangesRequested "ref"] })
  , expectEq "permission/no rewrite credit" 3 (code (rewritten local (withoutDebt waived)))
  , expectEq "permission/held cancellation" (Just "new") (resolveRevision ignored "rev1")
  , expectEq "permission/held link cannot strand" Unproved (referenceProof legacy "rev1" "new")
  , expectEq "permission/withdrawn reference" SetAside (referenceProof withdrawn "rev1" "new")
  , expectEq "permission/restored proof" Established (referenceProof restored "rev1" "new")
  , expectEq "permission/original reference" Established (referenceProof withdrawn "rev1" "rev1")
  , expectEq "permission/intermediate reference" Established (referenceProof chain "rev1" "new")
  , expectEq "permission/converging revisions" Unproved (referenceProof chain "rev1" "other")
  , expectEq "permission/order-independent carry" (Right "tip") (reviewHead chain "rev1")
  , expectEq "permission/broken intermediate" (Left (StaleReview "rev1")) (reviewHead broken "rev1")
  , expectEq "permission/same edge still active" Established
      (referenceProof (valid [(1, assertion), (2, assertion), (3, withdrawal)]) "rev1" "new")
  , expectEq "permission/no stranding by held map" Unproved
      (referenceProof (valid [(1, link HeldOnly "rev1" "new" RoleAddition), (2, withdrawal)]) "rev1" "new")
  , expectEq "permission/mixed withdrawal path" SetAside
      (referenceProof (valid [(1, assertion), (2, withdrawal), (3, next)]) "rev1" "tip")
  , expectEq "permission/held contradiction" (Just "new")
      (resolveRevision (valid [(1, assertion), (2, link HeldOnly "rev1" "different" BreaksReview)]) "rev1")
  , expectEq "permission/drop" Nothing (resolveRevision dropped "rev1")
  , expectEq "permission/withdrawal needs held target" (Left (MissingAssertion (EventId 1)))
      (graph [(2, WithdrawMap HeldOnly (EventId 1))])
  , expectEq "permission/withdrawal cannot target withdrawal" (Left (MissingAssertion (EventId 2)))
      (graph [(1, assertion), (2, withdrawal), (3, WithdrawMap RecordedHere (EventId 2))])
  , expectEq "permission/contradiction" (Left (ConflictingSuccessors "rev1"))
      (graph [(1, assertion), (2, replacement)])
  , expectEq "permission/withdrawn replacement" (Just "different")
      (resolveRevision (valid [(1, assertion), (2, withdrawal), (3, replacement)]) "rev1")
  , expectEq "permission/cycle" True (case graph [(1, assertion), (2, link RecordedHere "new" "rev1" SignatureOnly)] of
      Left RewriteCycle {} -> True
      _                    -> False)
  , expectEq "permission/iteration hides stale review only" [RefusedIterating, RefusedHoldActive (HoldId 1)]
      (refusals ((observing ordinaryReview { Review.rewrites = stale }) { Observations.head = Observed "new" })
        waived { State.iterating = True, State.holds = Set.singleton (HoldId 1) })
  , expectEq "permission/projected basis" (Just "new") (case rewritten local waived of
      Permitted basis -> Just basis.head
      Refused _       -> Nothing)
  ]
  where
    ps = case latestPatchset base.state of
      Just p  -> p
      Nothing -> error "fixture needs one patchset"
    newer       = build S.defaultScenario { S.patchsets = 2, S.debts = [(2, Nothing)] }
    contest     = RefusedContestedVerdict [approval.event, refusal.event]
    partial     = resolution { Verdict.supersedes = [approval.event] }
    observing c = base.observation { Observations.review = c }
    next        = link RewriteReceipt "new" "tip" SignatureOnly
    chain       = valid [(3, assertion), (1, next), (2, link RecordedHere "other" "tip" RoleAddition)]
    broken      = valid [(1, link RecordedHere "rev1" "new" BreaksReview), (2, next)]
    dropped     = valid [(1, AssertMap RecordedHere (Map.singleton "rev1" Dropped))]
    replacement = link RecordedHere "rev1" "different" BreaksReview
