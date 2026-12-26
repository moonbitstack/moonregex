// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

///|
/// An ECMA-262 `v` (`unicodeSets`) property of strings backed by `@moonucd/emoji`.
#derive(Eq, Compare, Hash, Debug)
pub(all) enum StringProp {
  BasicEmoji
  EmojiKeycapSequence
  RgiEmojiModifierSequence
  RgiEmojiFlagSequence
  RgiEmojiTagSequence
  RgiEmojiZwjSequence
  RgiEmoji
}

///|
/// Resolve a Unicode property of strings by name (`Basic_Emoji`, `RGI_Emoji`,
/// `Emoji_Keycap_Sequence`, `RGI_Emoji_Modifier_Sequence`,
/// `RGI_Emoji_Flag_Sequence`, `RGI_Emoji_Tag_Sequence`,
/// `RGI_Emoji_ZWJ_Sequence`).
pub fn string_property(name : StringView) -> StringProp? {
  match normalise_name(name) {
    "basicemoji" => Some(BasicEmoji)
    "emojikeycapsequence" => Some(EmojiKeycapSequence)
    "rgiemojimodifiersequence" => Some(RgiEmojiModifierSequence)
    "rgiemojiflagsequence" => Some(RgiEmojiFlagSequence)
    "rgiemojitagsequence" => Some(RgiEmojiTagSequence)
    "rgiemojizwjsequence" => Some(RgiEmojiZwjSequence)
    "rgiemoji" => Some(RgiEmoji)
    _ => None
  }
}

///|
fn emoji_kinds_of(prop : StringProp) -> Array[@emoji.EmojiKind] {
  match prop {
    BasicEmoji => [@emoji.Basic]
    EmojiKeycapSequence => [@emoji.Keycap]
    RgiEmojiModifierSequence => [@emoji.ModifierSeq]
    RgiEmojiFlagSequence => [@emoji.Flag]
    RgiEmojiTagSequence => [@emoji.TagFlag]
    RgiEmojiZwjSequence => [@emoji.ZwjSeq]
    RgiEmoji =>
      [
        @emoji.Basic,
        @emoji.Keycap,
        @emoji.Flag,
        @emoji.TagFlag,
        @emoji.ModifierSeq,
        @emoji.ZwjSeq,
      ]
  }
}

///|
/// A set of code points and multi-codepoint strings for ECMA-262 `v`
/// (`unicodeSets`) classes, combining a `CharSet`, a normalized explicit string
/// trie, and UTS #51 RGI emoji families delegated to `@moonucd/emoji`.
pub struct StringSet {
  chars : CharSet
  strings : Array[Array[Int32]]
  emoji_kinds : Array[@emoji.EmojiKind]
  excluded : Array[Array[Int32]]
  excluded_chars : CharSet
  icase : Bool
  priv trie : TrieNode
}

///|
pub impl Eq for StringSet with fn equal(self, other) {
  self.chars == other.chars &&
  self.strings == other.strings &&
  self.emoji_kinds == other.emoji_kinds &&
  self.excluded == other.excluded &&
  self.excluded_chars == other.excluded_chars &&
  self.icase == other.icase
}

///|
pub impl @debug.Debug for StringSet with fn to_repr(self) {
  @debug.Repr::opaque_(
    "StringSet",
    Repr(
      (
        self.chars.ranges.length(),
        self.strings.length(),
        self.emoji_kinds.length(),
      ),
    ),
  )
}

///|
fn make_string_set(
  chars : CharSet,
  strings : Array[Array[Int32]],
  emoji_kinds : Array[@emoji.EmojiKind],
  excluded : Array[Array[Int32]],
  excluded_chars : CharSet,
  icase : Bool,
) -> StringSet {
  let norm_s = normalise_seqs(strings)
  let norm_e = normalise_seqs(excluded)
  {
    chars,
    strings: norm_s,
    emoji_kinds,
    excluded: norm_e,
    excluded_chars,
    icase,
    trie: build_trie(norm_s, icase),
  }
}

///|
/// An empty string set.
pub fn StringSet::empty() -> StringSet {
  make_string_set(CharSet::empty(), [], [], [], CharSet::empty(), false)
}

///|
/// Lift a single-codepoint `CharSet` into a `StringSet`.
pub fn StringSet::from_charset(chars : CharSet) -> StringSet {
  make_string_set(chars, [], [], [], CharSet::empty(), false)
}

///|
/// Build a `StringSet` from a Unicode property of strings (`\p{RGI_Emoji}` etc.).
pub fn StringSet::from_property(prop : StringProp) -> StringSet {
  make_string_set(
    CharSet::empty(),
    [],
    emoji_kinds_of(prop),
    [],
    CharSet::empty(),
    false,
  )
}

///|
/// Build a `StringSet` from explicit string alternatives (`\q{abc|def}`).
pub fn StringSet::of_strings(
  items : Array[StringView],
  icase~ : Bool = false,
) -> StringSet {
  let mut chars = CharSet::empty()
  let strings : Array[Array[Int32]] = []
  for item in items {
    let cps : Array[Int32] = []
    for c in item {
      cps.push(c.to_int())
    }
    if cps.length() == 1 {
      let cs = CharSet::single(cps[0])
      chars = chars.union(if icase { cs.fold() } else { cs })
    } else {
      strings.push(cps)
    }
  }
  make_string_set(chars, strings, [], [], CharSet::empty(), icase)
}

///|
/// Whether the set may contain multi-codepoint or empty strings (disallowed
/// inside negated `[^...]` classes in ECMA-262 `v` mode).
pub fn StringSet::has_strings(self : StringSet) -> Bool {
  self.strings.length() > 0 || self.emoji_kinds.length() > 0
}

///|
/// The single-codepoint component of the set.
pub fn StringSet::charset(self : StringSet) -> CharSet {
  self.chars
}

///|
/// Whether the set is empty.
pub fn StringSet::is_empty(self : StringSet) -> Bool {
  self.chars.is_empty() &&
  self.strings.length() == 0 &&
  self.emoji_kinds.length() == 0
}

///|
/// Close the string set under simple case folding (`(?i)` / ECMA-262 `iv`).
pub fn StringSet::fold(self : StringSet) -> StringSet {
  make_string_set(
    self.chars.fold(),
    self.strings,
    self.emoji_kinds,
    self.excluded,
    self.excluded_chars.fold(),
    true,
  )
}

///|
/// Whether `s` is an exact member of this `StringSet`.
pub fn StringSet::contains(self : StringSet, s : StringView) -> Bool {
  let cps : Array[Int32] = []
  for c in s {
    cps.push(c.to_int())
  }
  self.contains_codes(cps)
}

///|
fn StringSet::contains_codes(self : StringSet, cps : Array[Int32]) -> Bool {
  if cps.length() == 1 && self.chars.contains(cps[0]) {
    return true
  }
  if self.strings.length() > 0 {
    let ends : Array[Int32] = []
    self.trie.match_ends(cps, 0, cps.length(), self.icase, ends)
    if ends.contains(cps.length()) {
      return true
    }
  }
  if self.emoji_kinds.length() > 0 && cps.length() > 0 {
    if cps.length() == 1 && self.excluded_chars.contains(cps[0]) {
      return false
    }
    if self.excluded.contains(cps) {
      return false
    }
    let buf = StringBuilder::StringBuilder()
    for c in cps {
      buf.write_char(c.unsafe_to_char())
    }
    match @emoji.classify_emoji(buf.to_string()[:]) {
      Some(k) => return self.emoji_kinds.contains(k)
      None => ()
    }
  }
  false
}

///|
/// Return all end code-point offsets matching at `sp` inside `chars[0..len)`,
/// sorted longest-first per ECMA-262 `v` `unicodeSets` semantics.
pub fn StringSet::match_ends(
  self : StringSet,
  chars : Array[Int32],
  sp : Int32,
  len : Int32,
) -> Array[Int32] {
  let out : Array[Int32] = []
  if self.strings.length() > 0 {
    self.trie.match_ends(chars, sp, len, self.icase, out)
  }
  if sp < len && self.chars.contains(chars[sp]) && !out.contains(sp + 1) {
    out.push(sp + 1)
  }
  if self.emoji_kinds.length() > 0 && sp < len {
    let max_take = if len - sp < 14 { len - sp } else { 14 }
    let mut k = max_take
    while k >= 1 {
      let buf = StringBuilder::StringBuilder()
      let seq : Array[Int32] = []
      for i in 0..<k {
        let cp = chars[sp + i]
        seq.push(cp)
        buf.write_char(cp.unsafe_to_char())
      }
      let blocked = (k == 1 && self.excluded_chars.contains(seq[0])) ||
        self.excluded.contains(seq)
      if !blocked {
        match @emoji.classify_emoji(buf.to_string()[:]) {
          Some(kind) =>
            if self.emoji_kinds.contains(kind) && !out.contains(sp + k) {
              out.push(sp + k)
            }
          None => ()
        }
      }
      k = k - 1
    }
  }
  out.sort_by((a, b) => b - a)
  out
}

///|
/// Union of two string sets.
pub fn StringSet::union(self : StringSet, other : StringSet) -> StringSet {
  let strings = self.strings + other.strings
  let kinds = merge_kinds(self.emoji_kinds, other.emoji_kinds)
  let excluded = self.excluded.filter(s => !other.contains_codes(s)) +
    other.excluded.filter(s => !self.contains_codes(s))
  let ex_chars = self.excluded_chars
    .difference(other.chars)
    .union(other.excluded_chars.difference(self.chars))
  make_string_set(
    self.chars.union(other.chars),
    strings,
    kinds,
    excluded,
    ex_chars,
    self.icase || other.icase,
  )
}

///|
/// Difference of two string sets (`--`).
pub fn StringSet::difference(self : StringSet, other : StringSet) -> StringSet {
  let chars = self.chars.difference(other.chars)
  let strings = self.strings.filter(s => !other.contains_codes(s))
  let kinds = self.emoji_kinds.filter(k => !other.emoji_kinds.contains(k))
  let excluded = self.excluded + other.strings
  let ex_chars = self.excluded_chars.union(other.chars)
  make_string_set(
    chars,
    strings,
    kinds,
    excluded,
    ex_chars,
    self.icase || other.icase,
  )
}

///|
/// Intersection of two string sets (`&&`).
pub fn StringSet::intersection(
  self : StringSet,
  other : StringSet,
) -> StringSet {
  let chars = self.chars.intersection(other.chars)
  let strings = self.strings.filter(s => other.contains_codes(s)) +
    other.strings.filter(s => self.contains_codes(s))
  let kinds = self.emoji_kinds.filter(k => other.emoji_kinds.contains(k))
  let excluded = self.excluded + other.excluded
  let ex_chars = self.excluded_chars.union(other.excluded_chars)
  make_string_set(
    chars,
    strings,
    kinds,
    excluded,
    ex_chars,
    self.icase || other.icase,
  )
}
