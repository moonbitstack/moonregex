// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

///|
/// Engine routing policy governing linear-time automata vs bounded backtracking.
///
/// - `Auto` (the default): runs linear-eligible patterns on the $O(n \cdot m)$
///   Lazy Hybrid DFA / Tagged PikeVM and routes superset features (backreferences,
///   recursion, lookaround, fuzzy quantifiers, PCRE verbs) to the bounded-step
///   backtracking VM.
/// - `LinearOnly`: statically rejects any pattern requiring backtracking at
///   `compile` time with `Refused::UnsupportedLinear`, guaranteeing strict linear
///   time and zero ReDoS exposure.
/// - `Backtrack`: forces the bounded-step backtracking VM even on linear patterns.
#derive(Eq, Compare, Hash, Debug)
pub(all) enum EnginePolicy {
  Auto
  LinearOnly
  Backtrack
}

///|
pub impl Default for EnginePolicy with fn default() -> EnginePolicy {
  Auto
}

///|
pub impl Show for EnginePolicy with fn output(self, logger) {
  logger.write_string(
    match self {
      Auto => "Auto"
      LinearOnly => "LinearOnly"
      Backtrack => "Backtrack"
    },
  )
}

///|
fn EnginePolicy::to_mode(self : EnginePolicy) -> @exec.EngineMode {
  match self {
    Auto => @exec.Auto
    LinearOnly => @exec.LinearOnly
    Backtrack => @exec.Backtrack
  }
}

///|
/// Resource ceilings governing compilation and matching.
#derive(Eq, Debug)
pub(all) struct Limits {
  /// Maximum backtracking VM steps before raising `Refused::Exceeded`
  /// (default: `10_000_000`, matching PCRE2).
  step_limit : Int32
  /// Maximum memory in bytes allocated to the Lazy Hybrid DFA state cache
  /// before flushing or falling back to Tagged PikeVM (default: `2_097_152`).
  dfa_cache_bytes : Int32
  /// Maximum number of Thompson NFA states permitted per compiled pattern
  /// (default: `100_000`).
  nfa_states_limit : Int32
  /// Maximum group/class nesting depth accepted by the parser (default: `64`).
  nest_limit : Int32
  /// Maximum subroutine recursion depth for `(?R)`/`(?1)`/`(?&name)`
  /// (default: `10_000`).
  recursion_limit : Int32
}

///|
/// Library preset for `Limits`.
pub let limits : Limits = {
  step_limit: 10000000,
  dfa_cache_bytes: 2097152,
  nfa_states_limit: 100000,
  nest_limit: 64,
  recursion_limit: 10000,
}

///|
pub impl Default for Limits with fn default() -> Limits {
  limits
}

///|
pub impl @moonknob.Mergeable for Limits with fn merge_into(
  self,
  other,
  merge,
  prefix,
) {
  let key = fn(name : String) -> String {
    if prefix.length() == 0 {
      name
    } else {
      @moonknob.Merge::scoped_name(prefix, name)
    }
  }
  {
    step_limit: merge.pick(
      key("step_limit"),
      self.step_limit,
      Some(other.step_limit),
    ),
    dfa_cache_bytes: merge.pick(
      key("dfa_cache_bytes"),
      self.dfa_cache_bytes,
      Some(other.dfa_cache_bytes),
    ),
    nfa_states_limit: merge.pick(
      key("nfa_states_limit"),
      self.nfa_states_limit,
      Some(other.nfa_states_limit),
    ),
    nest_limit: merge.pick(
      key("nest_limit"),
      self.nest_limit,
      Some(other.nest_limit),
    ),
    recursion_limit: merge.pick(
      key("recursion_limit"),
      self.recursion_limit,
      Some(other.recursion_limit),
    ),
  }
}

///|
/// Resolve a `Limits` record through `@moonknob.Merge` (`Preset < Config < Flat`).
#callsite(autofill(loc))
pub fn resolve_limits(
  config~ : Limits = limits,
  step_limit? : Int32,
  dfa_cache_bytes? : Int32,
  nfa_states_limit? : Int32,
  nest_limit? : Int32,
  recursion_limit? : Int32,
  wins~ : @moonknob.Wins = Extra,
  clash~ : @moonknob.OnClash[Limits] = Ignore,
  loc~ : SourceLoc,
) -> Limits {
  let m = @moonknob.Merge::new(wins)
  let merged : Limits = {
    step_limit: m.pick("step_limit", config.step_limit, step_limit),
    dfa_cache_bytes: m.pick(
      "dfa_cache_bytes",
      config.dfa_cache_bytes,
      dfa_cache_bytes,
    ),
    nfa_states_limit: m.pick(
      "nfa_states_limit",
      config.nfa_states_limit,
      nfa_states_limit,
    ),
    nest_limit: m.pick("nest_limit", config.nest_limit, nest_limit),
    recursion_limit: m.pick(
      "recursion_limit",
      config.recursion_limit,
      recursion_limit,
    ),
  }
  m.settle(clash, config, merged, "moonregex: limits and arguments", loc~)
}

///|
/// Configuration record controlling engine routing policy and resource ceilings.
#derive(Eq, Debug)
pub(all) struct RegexConfig {
  policy : EnginePolicy
  limits : Limits
}

///|
/// Library preset for `RegexConfig`: `Auto` routing with default `limits`.
pub let config : RegexConfig = { policy: Auto, limits, }

///|
pub impl Default for RegexConfig with fn default() -> RegexConfig {
  config
}

///|
pub impl @moonknob.Mergeable for RegexConfig with fn merge_into(
  self,
  other,
  merge,
  prefix,
) {
  let pk = if prefix.length() == 0 {
    "policy"
  } else {
    @moonknob.Merge::scoped_name(prefix, "policy")
  }
  let lk = if prefix.length() == 0 {
    "limits"
  } else {
    @moonknob.Merge::scoped_name(prefix, "limits")
  }
  {
    policy: merge.pick(pk, self.policy, Some(other.policy)),
    limits: merge.combine(self.limits, other.limits, prefix=lk),
  }
}

///|
/// Resolve a `RegexConfig` through `@moonknob.Merge` (`Preset < Config < Flat`).
#callsite(autofill(loc))
pub fn resolve_config(
  config~ : RegexConfig = config,
  policy? : EnginePolicy,
  step_limit? : Int32,
  dfa_cache_bytes? : Int32,
  nfa_states_limit? : Int32,
  nest_limit? : Int32,
  recursion_limit? : Int32,
  wins~ : @moonknob.Wins = Extra,
  clash~ : @moonknob.OnClash[RegexConfig] = Ignore,
  loc~ : SourceLoc,
) -> RegexConfig {
  let m = @moonknob.Merge::new(wins)
  let next_policy = m.pick("policy", config.policy, policy)
  let next_limits : Limits = {
    step_limit: m.pick("step_limit", config.limits.step_limit, step_limit),
    dfa_cache_bytes: m.pick(
      "dfa_cache_bytes",
      config.limits.dfa_cache_bytes,
      dfa_cache_bytes,
    ),
    nfa_states_limit: m.pick(
      "nfa_states_limit",
      config.limits.nfa_states_limit,
      nfa_states_limit,
    ),
    nest_limit: m.pick("nest_limit", config.limits.nest_limit, nest_limit),
    recursion_limit: m.pick(
      "recursion_limit",
      config.limits.recursion_limit,
      recursion_limit,
    ),
  }
  let merged : RegexConfig = { policy: next_policy, limits: next_limits, }
  m.settle(clash, config, merged, "moonregex: config and arguments", loc~)
}
