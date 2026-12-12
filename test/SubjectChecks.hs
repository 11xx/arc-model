{-# LANGUAGE OverloadedStrings #-}
-- | C4. The sealed replay supplies the syntax for each resolved identity.
module SubjectChecks ( subjectAnswers, subjectChecks ) where

import Arc.Model
import Arc.Model.Ledger.Verdict qualified as Verdict
import Arc.Model.State          qualified as State
import Generators ( Built(..), build )
import Render ( Check, expectEq )
import Scenario qualified as S


-- | One local approval of a dangerous edit by author under impl-model#high.
-- Only the effective reviewer and its resolved model enter independence.
examples :: [(String, Int, Decision)]
examples =
  [ ("ordinary-match",       3, ordinary    (Just "impl-model#high"))
  , ("ordinary-distinct",    0, ordinary    (Just "other-model#high"))
  , ("session-absent",       0, represented Nothing)
  , ("represented-match",    3, represented (Just "impl-model#low"))
  , ("represented-distinct", 0, represented (Just "other-model#high"))
  , ("represented-dotted",   0, represented (Just "worker.7"))
  , ("author-records",       0, approval "author"   (Just "reader") (Just "other-model#high") S.dangerPolicy)
  , ("author-reviews",       3, approval "recorder" (Just "author") (Just "other-model#high") S.dangerPolicy)
  , ("policy-off",           0, approval "recorder" (Just "reader") (Just "impl-model#low")   S.dangerPermittingSelfPolicy)
  , ("name-absent",          0, represented Nothing)
  , ("name-env",             3, represented (Just "impl-model#high"))
  ]
  where
    ordinary    model = approval "recorder" Nothing         model S.dangerPolicy
    represented model = approval "recorder" (Just "reader") model S.dangerPolicy

approval :: ActorId -> Maybe ActorId -> Maybe String -> Policy -> Decision
approval recorder subject coordinate policy = decide built.observation history
  where
    built = build S.defaultScenario { S.ledgerModel = True, S.policy = policy }
    history = built.state { State.verdicts = map recorded built.state.verdicts }
    recorded verdict = verdict
      { Verdict.actor      = recorder
      , Verdict.onBehalfOf = subject
      , Verdict.model      = modelCoordinate <$> coordinate
      }

-- | No waiver or unrelated refusal can answer the comparison.
status :: Decision -> Int
status (Permitted basis) | AuthorizedByVerdict _ <- basis.authorization = 0
status (Refused RefusedSelfApproval {})                                = 3
status _other                                                          = -1

subjectAnswers :: [(String, Int)]
subjectAnswers = [ (name, status actual) | (name, _, actual) <- examples ]

subjectChecks :: [Check]
subjectChecks =
  [ expectEq ("subject/" <> name) expected (status actual)
  | (name, expected, actual) <- examples
  ]
