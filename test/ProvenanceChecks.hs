-- | Historical run identities stay paired with their captured evidence.
module ProvenanceChecks ( provenanceChecks ) where

import Arc.Model ( comparisonRevision )
import Render ( Check, expectTrue )

import Data.List ( isInfixOf, isPrefixOf, tails )


provenanceChecks :: IO [Check]
provenanceChecks = do
  report <- readFile "REPORT.md"
  readme <- readFile "README.md"
  let capture = "evidence/repin/" <> take 8 comparisonRevision <> "/"
  build <- readFile (capture <> "build.txt")
  version <- readFile (capture <> "version.txt")
  pinnedDigest <- readFile (capture <> "binary.sha256")
  let resultLines = takeWhile (/= "## Comparison revision") (lines report)
        <> dropWhile (not . isPrefixOf "#### Results at arc `37b0e72`") (lines report)
      results = unlines resultLines
      comparison = unlines $ takeWhile (not . isPrefixOf "## ")
        $ drop 1 $ dropWhile (/= "## Comparison revision") (lines report)
  pure $
    [ expectTrue ("provenance: historical run " <> original)
        "historical revision must retain its paired rewritten source citation"
        (historicalLabel original `isInfixOf` results
          && pairedCitations original rewritten report)
    | (original, rewritten) <- revisionPairs
    ] <>
    [ expectTrue ("provenance: captured binary " <> short)
        "digest/build evidence or paired rewritten source citation missing"
        (all (`isInfixOf` resultBlock short report) [revision, digest]
          && pairedCitations revision rewritten report)
    | (short, revision, rewritten, digest) <- capturedBuilds
    ] <>
    [ expectTrue ("provenance: source mapping " <> original)
        "historical revision must retain an explicit rewritten source mapping"
        (("| `" <> original <> "` | `" <> rewritten <> "` |") `isInfixOf` comparison)
    | (original, rewritten) <- revisionPairs
    ] <>
    [ expectTrue "provenance: comparison revision pins the captured source"
        "comparison revision must name the captured master source"
        (comparisonRevision == "cad2a8007f2573aa8c5fb3417834f04a452d24ed")
    , expectTrue "provenance: pin matches clean executable capture"
        "build identity or executable digest differs from the comparison"
        (lines build == ["# arc build: " <> comparisonRevision <> " (clean)"]
          && lines version == ["arc 2026.9.29", "build: " <> comparisonRevision <> " (clean)"]
          && lines pinnedDigest == ["b049327c51c546821c4c9a9f752a1f8b488d1e4f6d327de17745ee6b4b315608"]
          && ("Its SHA-256 is `" <> take 64 pinnedDigest <> "`") `isInfixOf` comparison)
    , expectTrue "provenance: preceding comparisons"
        "each prior source, executable and capture must remain identifiable"
        (all (`isInfixOf` comparison)
          [ "480b2a853159d92fc7668bcb42868896d5e514ee"
          , "ae1099668755ce50fd4924b2f00cc088402daed79395f37653cbee76a731f370"
          , "evidence/repin/480b2a85/CAPTURE.md"
          , "3a95421e0a6e88b2c2d51746c67c1e6dc76ba885"
          , "a054e7c6b6fcb4635b38208cad130d1766390b19be1c6b12c680636c645a37fa"
          , "evidence/repin/3a95421e/CAPTURE.md"
          , "3d77fc1779f1a99ed548b36d5ce8e0c277de6ae2"
          , "8c97e4124c68c17ee1f669aee98601ba4796b6529229707260308a576ecccb03"
          , "evidence/repin/3d77fc17/CAPTURE.md"
          , "ccbfb797a8fb5d6efb335c665168307d629d21aa"
          , "eaa7084c4b963106208947ec74c8f3bdc4bd163cbcd391b549628594feccd840"
          , "evidence/repin/ccbfb797/CAPTURE.md"
          , "f8aa514db2a8b843178954ab636cb373c9d613bc"
          , "a77f6df80cad17c5c2188aea8649b8d0424add2f87bf9d2209bebf24c81964df"
          , "evidence/repin/f8aa514d/CAPTURE.md"
          ])
    , expectTrue "provenance: comparison source and binary identities"
        "comparison source pin must distinguish the captured binary's build"
        (all (`isInfixOf` comparison)
          [ comparisonRevision
          , "executable has build revision `cad2a8007f2573aa8c5fb3417834f04a452d24ed`"
          , "source revision"
          , "build revision"
          ])
    ] <>
    [ expectTrue "provenance: README explains signed source correspondence"
        "README must explain how historical result citations resolve"
        ("a rewritten id names the same tree in a signed commit" `isInfixOf` readme)
    ]

pairedCitations :: String -> String -> String -> Bool
pairedCitations original rewritten report =
  not (null occurrences) && all (isPrefixOf successor) occurrences
  where
    token = "`" <> original <> "`"
    successor = " (rewritten as `" <> rewritten <> "`)"
    mapping = "| " <> token <> " | `" <> rewritten <> "` |"
    citations = unlines $ filter (/= mapping) (lines report)
    occurrences = [drop (length token) suffix | suffix <- tails citations, token `isPrefixOf` suffix]

historicalLabel :: String -> String
historicalLabel "1170fb4" = "whose binary postdates arc `1170fb4`"
historicalLabel revision = "Results at arc `" <> revision <> "`"

resultBlock :: String -> String -> String
resultBlock revision = unlines . takeWhile (not . isPrefixOf "#") . drop 1
  . dropWhile (not . isInfixOf ("Results at arc `" <> revision <> "`")) . lines

revisionPairs :: [(String, String)]
revisionPairs =
  [ ("26f6bdc", "a5f9e03")
  , ("1170fb4", "c9f3ca1")
  , ("b320731", "5858200")
  , ("e10d981", "9464071")
  , ("01c618a", "0e178db")
  , ("3c0c537", "6de12b7")
  , ("37b0e72", "75d5610")
  ]

capturedBuilds :: [(String, String, String, String)]
capturedBuilds =
  [ ( "e10d981", "e10d981b01c1613fec0b5f0925492ed83df501f6"
    , "94640716c12a30791fe8af3278732d3d01833bfa"
    , "a23ef76b230a8e8a2501813dec724e985909ed97dd6f743b3c48d80848992a02" )
  , ( "01c618a", "01c618a92f08739edd4d4c5cb2573e637105571b"
    , "0e178db63f76e676774fc9356fd5761cba136ef7"
    , "a998a28104966ee53d47c254a7df4378c0c2ad0d10f10a79fadb622fb1b26555" )
  , ( "3c0c537", "3c0c53769114de1fac2a7179fdd0dcbf906d5142"
    , "6de12b7c75e9fc199eced539ce00c8e54fef41d6"
    , "4be7d0faa790f72a1f38bc9d0932c7dc9600c5f4bf0b81cab6ac953c411b5f3f" )
  , ( "37b0e72", "37b0e7274f772b03e8dbe9a9be4725536bffacfe"
    , "75d561037205db74feea3f14d3d9713c3bde111d"
    , "0887bd220854e3e9c75fc73ab463ee336171387f8f1091b61d60ddc62c9eeeea" )
  ]
