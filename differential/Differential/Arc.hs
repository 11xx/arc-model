{-# LANGUAGE DeriveAnyClass #-}
{- | Running a plan against the arc binary.

Every case gets a repository and a home of its own under one scratch root,
sealed by "Differential.Sandbox", so arc's ledger, worktrees, and
configuration never touch the operator's.
The binary is the one on @PATH@ unless the caller names another; the driver
adds nothing arc does not do on its own.
-}
module Differential.Arc
    ( Options(..)
    , Answer(..)
    , Outcome(..)
    , DryRun(..)
    , PostIntegration(..)
    , runPlan
    , runExecution
    , runCoverage
    , checkRefusedConflictingGates
    ) where

import Arc.Model ( DangerScope(..), DebtKind(..), ExternalKind(..), IntegrationShape(..), Policy, VerdictKind(..) )
import Scenario ( AssessmentMode(..), IneligibleMode(..) )
import Arc.Model.Policy qualified as Policy
import Differential.Plan
import Differential.IntegrationPlan ( PlanView, gateCommand, environmentCommand )
import Differential.IntegrationPlan qualified as IntegrationPlan
import Differential.Sandbox qualified as Sandbox

import Control.Exception ( IOException, throwIO, try )
import Control.Monad ( unless, when )
import Data.Aeson ( FromJSON, Value, eitherDecodeStrict' )
import Data.Aeson.Types ( parseEither )
import Data.ByteString.Builder ( stringUtf8, toLazyByteString )
import Data.ByteString qualified as BS
import Data.ByteString.Lazy qualified as BL
import Data.List ( isInfixOf, isPrefixOf )
import Data.Maybe ( listToMaybe )
import Data.Set ( Set )
import Data.Set qualified as Set
import GHC.Generics ( Generic )
import System.Directory ( createDirectoryIfMissing )
import System.Exit ( ExitCode(..) )
import System.FilePath ( (</>) )


data Options = Options
  { arcBinary :: !FilePath
  , verbose   :: !Bool
  }

-- | What @arc check --json@ said.
data Answer = Answer
  { ready    :: !Bool
  , blockers :: !(Set String)
  }
  deriving stock (Eq, Show)

-- | How a replay ended: with arc's answer, or with a command arc refused
-- that the plan did not expect it to.
data Outcome a = Answered a
               | ReplayFailed String
  deriving stock (Eq, Show, Functor)

{- | What @arc integrate --dry-run@ said, and what @arc check@ reports in the
same world: a permission carries the C19 plan fields, and refusals carry
the check's blockers with the check's exit code.
-}
data DryRun = DryRun
  { exit  :: !Int
  , after :: !Answer
  , plan  :: !(Maybe PlanView)
  }
  deriving stock (Eq, Show)

-- | What arc records once the plan has tried to integrate and audit: the
-- authorization basis the closure names, by which of its slots are filled,
-- the newest audit's verdict, the audit findings left open, and whether
-- @arc query --debt@ lists the change as owing a review.
data PostIntegration = PostIntegration
  { integrated        :: !Bool
  , basis             :: !(Set String)
  , auditVerdict      :: !(Maybe String)
  , openAuditFindings :: !Int
  , owed              :: !Bool
  }
  deriving stock (Eq, Show)

-- json shapes

data CheckOutput = CheckOutput
  { ready    :: Bool
  , blockers :: [CheckBlocker]
  }
  deriving stock (Generic)
  deriving anyclass (FromJSON)

newtype CheckBlocker = CheckBlocker { blocker :: String }
  deriving stock (Generic)
  deriving anyclass (FromJSON)

newtype FindingsOutput = FindingsOutput { findings :: [FindingRow] }
  deriving stock (Generic)
  deriving anyclass (FromJSON)

newtype FindingRow = FindingRow { id :: String }
  deriving stock (Generic)
  deriving anyclass (FromJSON)

newtype ReplicaId = ReplicaId { repository_id :: String }
  deriving stock (Generic)
  deriving anyclass (FromJSON)

data ShowOutput = ShowOutput
  { closure        :: Maybe ClosureRow
  , audit_verdicts :: Maybe [AuditRow]  -- ^ Absent where nothing was audited.
  }
  deriving stock (Generic)
  deriving anyclass (FromJSON)

data ClosureRow = ClosureRow
  { outcome       :: String
  , authorization :: Maybe BasisRow
  }
  deriving stock (Generic)
  deriving anyclass (FromJSON)

data BasisRow = BasisRow
  { verdict_event_id    :: Maybe String
  , external_verdict    :: Maybe Value
  , audit_debt_event_id :: Maybe String
  , reviewed_with_findings :: Maybe Value
  , replayed_approval :: Maybe Value
  }
  deriving stock (Generic)
  deriving anyclass (FromJSON)

newtype AuditRow = AuditRow { verdict :: String }
  deriving stock (Generic)
  deriving anyclass (FromJSON)

newtype AuditFindingsOutput = AuditFindingsOutput { findings :: [AuditFindingRow] }
  deriving stock (Generic)
  deriving anyclass (FromJSON)

newtype AuditFindingRow = AuditFindingRow { dispositions :: [Value] }
  deriving stock (Generic)
  deriving anyclass (FromJSON)

newtype DebtRow = DebtRow { change_id :: String }
  deriving stock (Generic)
  deriving anyclass (FromJSON)

-- the sandbox

data Sandbox = Sandbox
  { repo     :: !FilePath
  , peer     :: !FilePath  -- ^ A second repository, whose store stands in for a paired replica.
  , home     :: !FilePath
  , worktree :: !FilePath
  , sealed   :: !Sandbox.Sandbox
  }

changeSlug :: String
changeSlug = "work"

-- | The gate every case declares: it fails on demand, and its probe prints
-- the environment it is told to, or fails when told nothing.
gatesToml :: String
gatesToml = unlines
  [ "[gates.build]"
  , "command = " <> show gateCommand
  , "timeout = \"60s\""
  , "environment = " <> show environmentCommand
  ]

-- | The acceptance probe a brief declares: it fails on demand.
probesJson :: String
probesJson = "[{\"name\":\"accept\",\"command\":\"test -z \\\"$ACCEPT_FAIL\\\"\"}]"

-- | A second declaration of the required gate, in the operator's layer,
-- that disagrees with the project's on the command.
operatorGatesToml :: String
operatorGatesToml = unlines
  [ "[gates.build]"
  , "command = \"true\""
  ]

-- | The policy file, declaring these paths dangerous and the policy's
-- integration shape as the project's default. With no path, the file
-- declares no danger table at all.
policyToml :: Policy -> [FilePath] -> String
policyToml policy dangerous = unlines $
  [ "[policy]"
  , "forbid_self_approval = " <> bool policy.forbidSelfApproval
  , "require_declared_actor = " <> bool policy.requireDeclaredActor
  , ""
  , "[defaults.integration]"
  , "shape = " <> show (shapeFlag policy.shape)
  ]
  <> concat
  [ [ "", "[danger]", "paths = [" <> commaList [ show path | path <- dangerous ] <> "]" ]
  | not (null dangerous)
  ]
  where
    bool value = if value then "true" else "false"

-- | The paths a policy declares dangerous, given the file the change edits.
dangerPaths :: DangerScope -> FilePath -> [FilePath]
dangerPaths scope file = case scope of
  DangerScoped     -> [file]
  DangerOutside    -> ["untouched.txt"]
  DangerUndeclared -> []

-- | Run one plan in a fresh sandbox under the given directory and ask
-- arc for its answer.
runPlan :: Options -> FilePath -> Plan -> IO (Outcome Answer)
runPlan options root planned = do
  sandbox <- mkSandbox options root planned.policy
  outcome <- try (runSteps options sandbox planned.steps) :: IO (Either IOException ())
  case outcome of
    Left failure -> pure (ReplayFailed (show failure))
    Right ()     -> check options sandbox (checkDir sandbox planned) planned.probeAtCheck

{- | Run one plan in a fresh sandbox, ask arc for its decision, make the
plan's moves, and ask @arc integrate --dry-run@ what an integration would
do now, then @arc check@ why.
-}
runExecution :: Options -> FilePath -> Plan -> IO (Outcome DryRun)
runExecution options root planned = do
  sandbox <- mkSandbox options root planned.policy
  let dir = checkDir sandbox planned
  outcome <- try (runSteps options sandbox planned.steps) :: IO (Either IOException ())
  case outcome of
    Left failure -> pure (ReplayFailed (show failure))
    Right ()     -> check options sandbox dir planned.probeAtCheck >>= \case
      ReplayFailed failure -> pure (ReplayFailed failure)
      Answered _           -> do
        moved <- try (runSteps options sandbox planned.execution) :: IO (Either IOException ())
        case moved of
          Left failure -> pure (ReplayFailed (show failure))
          Right ()     -> do
            (code, out, err) <- arc options sandbox dir (Declared "author") probeEnv ["integrate", changeSlug, "--dry-run", "--json"] ""
            projected <- if code == ExitSuccess then readPlan sandbox dir out err else pure (Right Nothing)
            case projected of
              Left failure -> pure (ReplayFailed failure)
              Right found  -> fmap (\answer -> DryRun (exitNumber code) answer found) <$> check options sandbox dir planned.probeAtCheck
  where
    probeEnv = [ ("PROBE_ENV", identity) | Just identity <- [planned.probeAtCheck] ]
    exitNumber = \case
      ExitSuccess      -> 0
      ExitFailure code -> code
    readPlan sandbox dir out err = do
      (_, observedHead, _) <- gitOut sandbox dir ["rev-parse", "HEAD"]
      (_, observedTarget, _) <- gitOut sandbox dir ["rev-parse", "master"]
      (_, merged, _) <- gitOut sandbox dir ["merge-tree", "--write-tree", "master", "HEAD"]
      (_, shown, _) <- arc options sandbox dir (Declared "author") [] ["show", changeSlug, "--json"] ""
      pure $ do
        state <- either (Left . ("plan state JSON: " <>)) Right (eitherDecodeStrict' (utf8 shown))
        document <- either (Left . ("plan JSON: " <>)) Right (eitherDecodeStrict' (utf8 out))
        let coordinates = IntegrationPlan.Coordinates
              { head = trim observedHead, target = trim observedTarget, tree = maybe "" trim (listToMaybe (lines merged)), state = state }
        either (\failure -> Left ("plan fields: " <> failure <> "; stderr: " <> trim err)) (Right . Just)
          (parseEither (IntegrationPlan.projectPlan coordinates) document)

{- | Run one plan in a fresh sandbox, ask arc for its decision, make the
plan's moves, integrate for real, record the plan's audits, and read back
what arc recorded. An integration or audit arc refuses is part of the
answer, not a broken replay.
-}
runCoverage :: Options -> FilePath -> Plan -> IO (Outcome PostIntegration)
runCoverage options root planned = do
  sandbox <- mkSandbox options root planned.policy
  let dir = checkDir sandbox planned
  outcome <- try (runSteps options sandbox (planned.steps)) :: IO (Either IOException ())
  case outcome of
    Left failure -> pure (ReplayFailed (show failure))
    Right ()     -> check options sandbox dir planned.probeAtCheck >>= \case
      ReplayFailed failure -> pure (ReplayFailed failure)
      Answered _           -> do
        acted <- try (runSteps options sandbox planned.execution) :: IO (Either IOException ())
        case acted of
          Left failure -> pure (ReplayFailed (show failure))
          Right ()     -> do
            _ <- arc options sandbox dir (Declared "author") probeEnv ["integrate", changeSlug] ""
            audited <- try (runSteps options sandbox planned.audits) :: IO (Either IOException ())
            either (pure . ReplayFailed . show) (const (recorded options sandbox)) audited
  where
    probeEnv = [ ("PROBE_ENV", identity) | Just identity <- [planned.probeAtCheck] ]

-- | Read what arc recorded about the change after its integration.
recorded :: Options -> Sandbox -> IO (Outcome PostIntegration)
recorded options sandbox = do
  (_, shown, _)  <- arc options sandbox sandbox.repo (Declared "author") [] ["show", changeSlug, "--json"] ""
  (_, audits, _) <- arc options sandbox sandbox.repo (Declared "author") [] ["findings", changeSlug, "--audit", "--format", "json"] ""
  (_, owing, _)  <- arc options sandbox sandbox.repo (Declared "author") [] ["query", "--debt", "--json"] ""
  pure $ case (decoded shown, decoded audits, decoded owing) of
    (Right (ShowOutput closure auditRows), Right (AuditFindingsOutput findingRows), Right debtRows) -> Answered PostIntegration
      { integrated        = maybe False ((== "integrated") . (.outcome)) closure
      , basis             = maybe Set.empty slots (closure >>= (.authorization))
      , auditVerdict      = (.verdict) <$> listToMaybe (reverse (concat auditRows))
      , openAuditFindings = length [ () | AuditFindingRow [] <- findingRows ]
      , owed              = not (null (debtRows :: [DebtRow]))
      }
    (Left failure, _, _) -> ReplayFailed ("show JSON: " <> failure)
    (_, Left failure, _) -> ReplayFailed ("findings JSON: " <> failure)
    (_, _, Left failure) -> ReplayFailed ("query JSON: " <> failure)
  where
    decoded :: FromJSON a => String -> Either String a
    decoded = eitherDecodeStrict' . utf8
    slots basisRow = Set.fromList $ concat
      [ [ "verdict"  | Just _ <- [basisRow.verdict_event_id] ]
      , [ "debt"     | Just _ <- [basisRow.audit_debt_event_id] ]
      , [ "external" | Just _ <- [basisRow.external_verdict] ]
      , [ "reviewed_with_findings" | Just _ <- [basisRow.reviewed_with_findings] ]
      , [ "replayed-identical" | Just _ <- [basisRow.replayed_approval] ]
      ]

-- | Where the decision is asked: the change's worktree, or the main checkout
-- once the branch is gone.
checkDir :: Sandbox -> Plan -> FilePath
checkDir sandbox planned = if planned.inWorktree then sandbox.worktree else sandbox.repo

-- | Seal a fresh sandbox at the given root and lay out its repository. A
-- sandbox whose self-check refuses is thrown, so nothing runs in it.
mkSandbox :: Options -> FilePath -> Policy -> IO Sandbox
mkSandbox options root policy = do
  createDirectoryIfMissing True root
  sealed <- either throwIO pure =<< Sandbox.seal root
  let sandboxRoot = Sandbox.root sealed
      repo        = sandboxRoot </> "repo"
      home        = sandboxRoot </> "home"
      sandbox     = Sandbox { repo = repo, peer = sandboxRoot </> "peer", home = home, worktree = home </> ".worktrees" </> ("repo-" <> changeSlug), sealed = sealed }
  createDirectoryIfMissing True (repo </> ".arc")
  writeFile (repo </> ".arc" </> "gates.toml") gatesToml
  writeFile (repo </> ".arc" </> "policy.toml") (policyToml policy [ "danger.txt" | policy.danger /= DangerUndeclared ])
  writeFile (repo </> "README.md") "differential fixture\n"
  git sandbox repo ["init", "-q", "-b", "master"]
  git sandbox repo ["config", "user.name", "Tester"]
  git sandbox repo ["config", "user.email", Sandbox.gitEmail]
  git sandbox repo ["config", "commit.gpgsign", "false"]
  git sandbox repo ["add", "."]
  git sandbox repo ["commit", "-q", "-m", "init"]
  _ <- arc options sandbox repo (Declared "author") [] ["begin", changeSlug, "--worktree=" <> sandbox.worktree] ""
  pure sandbox

runSteps :: Options -> Sandbox -> [Step] -> IO ()
runSteps options sandbox = mapM_ step
  where
    wt        = sandbox.worktree
    author    = Declared "author"
    step = \case
      Commit file trailer -> do
        appendFile (wt </> file) "work\n"
        git sandbox wt ["add", file]
        git sandbox wt (["commit", "-q", "-m", "edit " <> file] <> concat [ ["-m", "Implemented-by: " <> by] | Just by <- [trailer] ])
      Revert ->
        git sandbox wt ["revert", "--no-edit", "HEAD"]
      Snapshot contributors model ->
        expect =<< arc options sandbox wt author [ ("ARC_MODEL", coordinate) | Just coordinate <- [model] ]
          (["snapshot", changeSlug] <> [ "--contributors=" <> commaList contributors | not (null contributors) ]) ""
      Verify run -> do
        -- a failing gate makes verify exit non-zero after recording the
        -- evidence, which is the run the plan asked for, and so does a run
        -- against the merge whose probe yields nothing
        when run.dirty (appendFile (wt </> "README.md") "uncommitted\n")
        (_, help, _) <- arc options sandbox wt author [] ["verify", "--help"] ""
        let target = if run.against then ["--against", "master"] else ["--gate", "build"]
            rerun  = [ "--rerun" | "--rerun" `isInfixOf` help ]
        (if run.fails || run.against then allowRefusal else expect) =<< arc options sandbox wt author (gateEnv run) (["verify", changeSlug] <> target <> rerun) ""
        when run.dirty (git sandbox wt ["checkout", "--", "README.md"])
      WaiveDirty ->
        expect =<< arc options sandbox wt author [] ["verify", changeSlug, "--command", "true", "--waive-dirty", "generated output"] ""
      AdvanceTarget -> do
        writeFile (sandbox.repo </> "target.txt") "target\n"
        git sandbox sandbox.repo ["add", "target.txt"]
        git sandbox sandbox.repo ["commit", "-q", "-m", "the target moves"]
      ConflictTarget file -> do
        writeFile (sandbox.repo </> file) "target\n"
        git sandbox sandbox.repo ["add", file]
        git sandbox sandbox.repo ["commit", "-q", "-m", "the target adds " <> file]
      Brief -> do
        (_, base, _) <- gitOut sandbox wt ["rev-parse", "HEAD"]
        expect =<< arc options sandbox wt author [] ["brief", changeSlug, "--body-file", "-", "--base", trim base, "--probes-json", probesJson] "contract\n"
      ProbeBaseline fails ->
        allowRefusal =<< arc options sandbox wt author (acceptEnv fails) ["verify", changeSlug, "--probe", "accept", "--probe-phase", "baseline"] ""
      ProbeFinal fails ->
        allowRefusal =<< arc options sandbox wt author (acceptEnv fails) ["verify", changeSlug, "--probe", "accept", "--probe-phase", "final"] ""
      DeleteBranch -> do
        git sandbox sandbox.repo ["worktree", "remove", "--force", wt]
        git sandbox sandbox.repo ["branch", "-D", "arc/" <> changeSlug]
      Iterate ->
        expect =<< arc options sandbox wt author [] ["iterating", changeSlug] ""
      ConflictDeclarations -> do
        createDirectoryIfMissing True (sandbox.repo </> ".git" </> "arc")
        writeFile (sandbox.repo </> ".git" </> "arc" </> "operator-policy.toml") operatorGatesToml
      MoveTarget -> do
        writeFile (sandbox.repo </> "target-after.txt") "after\n"
        git sandbox sandbox.repo ["add", "target-after.txt"]
        git sandbox sandbox.repo ["commit", "-q", "-m", "the target moves after the decision"]
      -- arc reads policy from the target's commits; the file the change
      -- edits is dangerous exactly when the policy scopes it so, as the
      -- plan's own policy has danger.txt
      MovePolicy policy file -> do
        writeFile (sandbox.repo </> ".arc" </> "policy.toml") (policyToml policy (dangerPaths policy.danger file))
        git sandbox sandbox.repo ["commit", "-q", "-m", "the policy moves after the decision", "--", ".arc/policy.toml"]
      Audit kind independent model mode -> do
        -- arc refuses an audit of a change that did not integrate, which is
        -- the answer when the plan's integration was refused
        let assessmentFile = sandbox.home </> "audit-assessment.json"
        writeFile assessmentFile (assessmentJson mode (maybe "unrecorded-model" modelSlug model) (model >>= modelEffort))
        allowRefusal =<< arc options sandbox sandbox.repo (Declared (if independent then "other" else "author")) [ ("ARC_MODEL", coordinate) | Just coordinate <- [model] ]
          (["audit", changeSlug, "--verdict", verdictFlag kind, "--body", "audit"]
            <> [ "--findings-json" | kind == ChangesRequested ] <> [ "-" | kind == ChangesRequested ]
            <> [ "--assessment=" <> assessmentFile | mode /= AssessmentNone ])
          (if kind == ChangesRequested then "[{\"summary\":\"audit\",\"body\":\"raised\",\"severity\":\"major\",\"blocking\":true}]" else "")
      -- the store is one for every checkout, so the pairing is made from the
      -- main checkout, which outlives a deleted branch
      WithholdAuthority -> do
        createDirectoryIfMissing True sandbox.peer
        git sandbox sandbox.peer ["init", "-q", "-b", "master"]
        git sandbox sandbox.peer ["config", "user.name", "Tester"]
        git sandbox sandbox.peer ["config", "user.email", Sandbox.gitEmail]
        git sandbox sandbox.peer ["config", "commit.gpgsign", "false"]
        git sandbox sandbox.peer ["commit", "-q", "--allow-empty", "-m", "peer"]
        (_, listed, _) <- arc options sandbox sandbox.peer author [] ["replica", "id", "--json"] ""
        peerId <- case eitherDecodeStrict' (utf8 listed) of
          Right (ReplicaId found) -> pure found
          Left failure            -> ioError (userError ("replica id JSON: " <> failure))
        expect =<< arc options sandbox sandbox.repo author [] ["replica", "init", "here"] ""
        expect =<< arc options sandbox sandbox.repo author [] ["replica", "pair", "elsewhere", "--repository-id", peerId] ""
        expect =<< arc options sandbox sandbox.repo author [] ["replica", "authority", "offer", "--to", "elsewhere"] ""
      Review identity kind model ->
        -- a verdict nobody declared is refused where policy requires a
        -- declared actor; the plan asks anyway, because the model records it
        allowRefusal =<< arc options sandbox wt identity [ ("ARC_MODEL", coordinate) | Just coordinate <- [model] ] (["review", changeSlug, "--verdict", verdictFlag kind, "--body", "review"] <> causeFlag kind) ""
      Finding identity ->
        expect =<< arc options sandbox wt identity [] ["review", changeSlug, "--verdict", "comment-only", "--findings-json", "-"]
          "[{\"summary\":\"finding\",\"body\":\"raised\",\"severity\":\"major\",\"blocking\":true}]"
      ResolveFinding -> do
        (_, listed, _) <- arc options sandbox wt author [] ["findings", changeSlug, "--format", "json"] ""
        identifier <- case eitherDecodeStrict' (utf8 listed) of
          Right (FindingsOutput rows) | Just row <- listToMaybe rows -> pure row.id
          Right _                                                    -> ioError (userError "no finding to resolve")
          Left failure                                               -> ioError (userError ("findings JSON: " <> failure))
        expect =<< arc options sandbox wt (Declared "other") [] ["resolve", changeSlug, identifier, "--status", "resolved", "--evidence", "repaired"] ""
      Debt kind mode -> do
        -- arc refuses an ineligible-review debt where the patchset has no
        -- verdict to name or the assessment says the read counts, which is
        -- the answer when the model's ledger holds no such debt
        let assessmentFile = sandbox.home </> "debt-assessment.json"
        writeFile assessmentFile (debtAssessmentJson (mode == IneligibleEligibleFile))
        (if kind == Just IneligibleReview then allowRefusal else expect) =<< arc options sandbox wt author []
          ( ["debt", changeSlug, "--reason", "coverage"]
          <> [ "--kind=" <> debtKindFlag k | Just k <- [kind] ]
          <> (if kind /= Just IneligibleReview then [] else case mode of
                IneligibleDeclared -> ["--qualifier", "same-model", "--route-version", "rv1"]
                _assessed          -> ["--assessment=" <> assessmentFile]) )
          ""
      External kind -> do
        (_, revision, _) <- gitOut sandbox wt ["rev-parse", "HEAD"]
        expect =<< arc options sandbox wt author []
          [ "external", "verdict", changeSlug, "--verdict", externalFlag kind
          , "--decided-by", "upstream", "--reference", "upstream/1", "--revision", trim revision
          ] ""
      CommitUnrecorded -> do
        appendFile (wt </> "later.txt") "later\n"
        git sandbox wt ["add", "later.txt"]
        git sandbox wt ["commit", "-q", "-m", "after the last snapshot"]
      -- arc reads gate declarations from the target's commits
      EditGates -> do
        declared <- readFile (sandbox.repo </> ".arc" </> "gates.toml")
        length declared `seq` writeFile (sandbox.repo </> ".arc" </> "gates.toml") (replaceOnce "test -z" "test  -z" declared)
        git sandbox sandbox.repo ["commit", "-q", "-m", "the gate declaration moves", "--", ".arc/gates.toml"]
    gateEnv run = [ ("GATE_FAIL", "1") | run.fails ] <> [ ("PROBE_ENV", identity) | Just identity <- [run.probeYields] ]
    acceptEnv fails = [ ("ACCEPT_FAIL", "1") | fails ]
    expect (code, _, err) = unless (code == ExitSuccess) (ioError (userError ("arc refused: " <> trim err)))
    allowRefusal (code, _, err) = when (options.verbose && code /= ExitSuccess) (putStrLn ("  (refused as the plan allows: " <> trim err <> ")"))

{- | Ask arc for its decision from the given checkout. A check arc refuses
outright answers no blockers; the one such refusal a plan produces, a
conflicting gate declaration, is recorded under
'checkRefusedConflictingGates' so it can be compared, and any other is a
replay that broke.
-}
check :: Options -> Sandbox -> FilePath -> Maybe String -> IO (Outcome Answer)
check options sandbox dir probe = do
  (_, out, err) <- arc options sandbox dir (Declared "author") [ ("PROBE_ENV", identity) | Just identity <- [probe] ] ["check", changeSlug, "--json"] ""
  pure $ case eitherDecodeStrict' (utf8 out) of
    Right (CheckOutput isReady found) -> Answered Answer { ready = isReady, blockers = Set.fromList (map (.blocker) found) }
    Left failure
      | "error: conflicting gate declarations" `isPrefixOf` err -> Answered Answer { ready = False, blockers = Set.singleton checkRefusedConflictingGates }
      | otherwise -> ReplayFailed ("check JSON: " <> failure <> "; stderr: " <> trim err)

-- | The name the differential gives arc's refusal to check at all under
-- conflicting gate declarations. It is not one of arc's blockers.
checkRefusedConflictingGates :: String
checkRefusedConflictingGates = "check-refused:conflicting-gate-declarations"


-- processes

arc :: Options -> Sandbox -> FilePath -> Identity -> [(String, String)] -> [String] -> String -> IO (ExitCode, String, String)
arc options sandbox dir identity extra args input = do
  when options.verbose (putStrLn ("  $ arc " <> unwords args))
  Sandbox.readProcess sandbox.sealed dir (extra <> [ ("ARC_ACTOR", actor) | Declared actor <- [identity] ]) options.arcBinary args input

git :: Sandbox -> FilePath -> [String] -> IO ()
git sandbox dir args = do
  (code, _, err) <- gitOut sandbox dir args
  unless (code == ExitSuccess) (ioError (userError ("git " <> unwords args <> ": " <> trim err)))

gitOut :: Sandbox -> FilePath -> [String] -> IO (ExitCode, String, String)
gitOut sandbox dir args = Sandbox.readProcess sandbox.sealed dir [] "git" args ""

-- flags and small strings

verdictFlag :: VerdictKind -> String
verdictFlag = \case
  Approved         -> "approved"
  ChangesRequested -> "changes-requested"
  CommentOnly      -> "comment-only"

causeFlag :: VerdictKind -> [String]
causeFlag = \case
  ChangesRequested -> ["--cause", "executor"]
  _uncaused        -> []

shapeFlag :: IntegrationShape -> String
shapeFlag = \case
  ShapeFastForwardOnly -> "ff-only"
  ShapeMergeCommit     -> "no-ff"

externalFlag :: ExternalKind -> String
externalFlag = \case
  ExternalApproved         -> "approved"
  ExternalChangesRequested -> "changes-requested"
  ExternalRejected         -> "rejected"

debtKindFlag :: DebtKind -> String
debtKindFlag = \case
  NothingRead           -> "nothing-read"
  MergeResolutionUnread -> "merge-resolution-unread"
  RepairUnread          -> "repair-unread"
  ContributorOnly       -> "contributor-only"
  IneligibleReview      -> "ineligible-review"
  IndependentReview     -> "independent-review"

-- | The slug and the effort of a recorded @model#effort@ coordinate.
modelSlug, modelSuffix :: String -> String
modelSlug   = takeWhile (/= '#')
modelSuffix = drop 1 . dropWhile (/= '#')

modelEffort :: String -> Maybe String
modelEffort coordinate = case modelSuffix coordinate of
  ""     -> Nothing
  effort -> Just effort

-- | The @agent-routing assess --json@ file an audit hands to arc, saying
-- what the mode says of an auditor recorded under this model and effort.
assessmentJson :: AssessmentMode -> String -> Maybe String -> String
assessmentJson mode auditor effort = assessment
  (if mode == AssessmentIneligible then "ineligible" else "eligible")
  [ "same-family" | mode == AssessmentIneligible ]
  (case mode of
     AssessmentNoIdentities -> []
     AssessmentOtherModel   -> ["somebody-else"]
     _described             -> [auditor])
  (case mode of
     AssessmentOtherEffort -> "xhigh"
     _described            -> maybe "high" id effort)
  (if mode == AssessmentAuthorsOmitted then [] else [["impl-model"]])

-- | The assessment file an @ineligible-review@ debt is declared from.
debtAssessmentJson :: Bool -> String
debtAssessmentJson eligible
  | eligible  = assessment "eligible" [] ["reviewer-model"] "high" [["impl-model"]]
  | otherwise = assessment "ineligible" ["same-model"] ["reviewer-model"] "high" [["impl-model"]]

-- | One @agent-routing-assessment/1@ document.
assessment :: String -> [String] -> [String] -> String -> [[String]] -> String
assessment independence qualifiers identities effort authors = concat
  [ "{\"schema\":\"agent-routing-assessment/1\",\"independence\":", show independence
  , ",\"qualifiers\":[", commaList' (map show qualifiers), "],\"route_version\":\"rv1\""
  , ",\"debt_kind\":\"ineligible-review\",\"floor\":2"
  , ",\"reviewer\":{\"identities\":[", commaList' (map show identities), "],\"effort\":", show effort, ",\"model\":\"reviewer\",\"family\":\"claude\",\"review_tier\":2}"
  , ",\"authors\":[", commaList' [ "{\"identities\":[" <> commaList' (map show names) <> "],\"effort\":\"high\",\"family\":\"claude\",\"floor\":2,\"model\":\"author\"}" | names <- authors ], "]}"
  ]
  where
    commaList' = foldr (\item rest -> if null rest then item else item <> "," <> rest) ""

commaList :: [String] -> String
commaList = foldr1 (\item rest -> item <> "," <> rest)

-- | A process's output as the UTF-8 it was printed in; arc prints more than
-- ASCII.
utf8 :: String -> BS.ByteString
utf8 = BL.toStrict . toLazyByteString . stringUtf8

trim :: String -> String
trim = unwords . words

replaceOnce :: String -> String -> String -> String
replaceOnce needle replacement haystack = case breakOn haystack of
  Just (before, after) -> before <> replacement <> after
  Nothing              -> haystack
  where
    breakOn text
      | needle `isPrefixOf` text = Just ("", drop (length needle) text)
      | otherwise = case text of
          []     -> Nothing
          c : cs -> do
            (before, after) <- breakOn cs
            pure (c : before, after)
