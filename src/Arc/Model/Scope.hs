-- | C47 and C49. Paths, registry answers and local preflights are observations.
module Arc.Model.Scope
    ( Admission(..)
    , Directive(..)
    , SiblingBrief(..)
    , ScopeReport(..)
    , siblings
    , excluded
    , Member(..)
    , Partner(..)
    , blockingPartners
    , LandingGroup(..)
    , LandingResult(..)
    , coordinateLanding
    ) where

import Arc.Model.Identifiers

import Data.List ( isPrefixOf, nub, sort )
import Data.Maybe ( mapMaybe )
import Data.Set qualified as Set


-- | Authority of an admitted fact at this destination.
data Admission = Local | WithWaiver | FactsOnly
  deriving stock (Eq, Ord, Show)

data Directive = Changed | Unaffected String | DeferredTo String
  deriving stock (Eq, Ord, Show)

data SiblingBrief = SiblingBrief
  { admission :: !Admission
  , enforce   :: !Bool
  , entries   :: ![(FilePath, Directive)]
  }
  deriving stock (Eq, Ord, Show)

data ScopeReport = ScopeReport
  { missingChanged   :: ![FilePath]
  , excludedTouched  :: ![(FilePath, Directive)]
  , undeclared       :: ![FilePath]
  , conflicts        :: ![FilePath]
  , unchangedBlock   :: !Bool
  , excludedBlock    :: !Bool
  }
  deriving stock (Eq, Ord, Show)

-- C47. A waiver replaces the prior contract. Otherwise exclusion checks
-- retain each earlier brief's own exceptions and enforcement mode.
effective :: [SiblingBrief] -> [SiblingBrief]
effective = foldl' add []
  where
    add older brief = brief : [ b | brief.admission == FactsOnly, b <- older ]

classification :: SiblingBrief -> FilePath -> Maybe (FilePath, Directive)
classification brief path = case matches of
  [] -> Nothing
  _  -> Just (prefix, case choices of
    [directive] -> directive
    _ -> Changed)
  where
    matches = [ p | (p, _) <- brief.entries, p == path || (p <> "/") `isPrefixOf` path ]
    prefix = maximum matches
    choices = nub [ d | (p, d) <- brief.entries, p == prefix ]

-- C47
excluded :: [SiblingBrief] -> FilePath -> Bool
excluded briefs path = any (not . null . exclusions path) (effective briefs)

exclusions :: FilePath -> SiblingBrief -> [(FilePath, Directive)]
exclusions path brief =
  [ (path, d) | Just (_, d) <- [classification brief path], d /= Changed ]

-- C47. History ends at the patchset's bound brief. Nothing denotes an
-- unreadable diff. Just [] denotes a successfully observed empty diff.
siblings :: [SiblingBrief] -> Maybe [FilePath] -> ScopeReport
siblings history diff = case effective history of
  [] -> ScopeReport [] [] [] [] False False
  briefs@(current : prior) ->
    let paths = sort (nub (maybe [] id diff))
        classify = classification current
        changed = [ p | (p, Changed) <- mapMaybe classify paths ]
        prefixes = nub (map fst current.entries)
        missing = [ p | p <- prefixes, classify p == Just (p, Changed), p `notElem` changed ]
        hits = [ (b, hit) | path <- paths, b <- briefs, hit <- exclusions path b ]
        legacy = [ p | p <- prefixes, length (nub [ d | (q, d) <- current.entries, p == q ]) > 1 ]
        retained b = b.enforce && any ((/= Changed) . snd) b.entries
    in ScopeReport
      { missingChanged  = missing
      , excludedTouched = nub (map snd hits)
      , undeclared      = filter ((== Nothing) . classify) paths
      , conflicts       = legacy
      , unchangedBlock  = current.enforce && (null current.entries || diff == Nothing || not (null missing))
      , excludedBlock   = any ((.enforce) . fst) hits || (diff == Nothing && any retained prior)
      }

data Member = Member String ChangeId
  deriving stock (Eq, Ord, Show)

data Partner = PartnerOpen | Integrated | Abandoned | SupersededPartner | Missing | Unreachable
  deriving stock (Eq, Ord, Show)

-- C49. Solo transitions cannot assume that an unreachable edge is satisfied.
blockingPartners :: [(Member, Partner)] -> [Member]
blockingPartners links = [ member | (member, status) <- links, status /= Integrated ]

data LandingGroup refusal = LandingGroup
  { repository :: !String
  , members    :: ![(ChangeId, [(Member, Partner)])]
  , preflight  :: !(Either refusal ())  -- ^ All local requirements apart from the supplied links.
  , installs   :: !Bool
  }
  deriving stock (Eq, Ord, Show)

data LandingResult refusal = PreflightRefused
                           | LocalRefusal String refusal
                           | Preview [String]
                           | Partial [String] String
                           | Landed [String]
  deriving stock (Eq, Ord, Show)

-- C49. Preflight the whole graph before consuming any installation result.
coordinateLanding :: Bool -> [LandingGroup refusal] -> LandingResult refusal
coordinateLanding dryRun groups
  | null groups || length (nub names) /= length names = PreflightRefused
  | any (null . (.members)) groups = PreflightRefused
  | length nodes /= Set.size (Set.fromList (map fst nodes)) = PreflightRefused
  | not (all closed nodes) = PreflightRefused
  | (repo, refusal) : _ <- [ (g.repository, r) | g <- groups, Left r <- [g.preflight] ]
      = LocalRefusal repo refusal
  | dryRun = Preview names
  | otherwise = case break (not . (.installs)) groups of
      (_, [])          -> Landed names
      (done, failed:_) -> Partial (map (.repository) done) failed.repository
  where
    names = map (.repository) groups
    nodes = [ (Member g.repository c, links) | g <- groups, (c, links) <- g.members ]
    closed (source, links) = all (satisfied source) links
    satisfied source (peer, Integrated) = peer /= source && lookup peer nodes == Nothing
    satisfied source (peer, PartnerOpen) = peer /= source
      && maybe False (elem (source, PartnerOpen)) (lookup peer nodes)
    satisfied _ _ = False
