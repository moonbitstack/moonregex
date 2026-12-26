// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

// ---------------------------------------------------------------------------
// Case folding
// ---------------------------------------------------------------------------

///|
/// The simple fold of a code point: the one character it becomes when case
/// stops counting. A code point whose fold is longer than one character, `ß`
/// to `ss`, is its own, since a class holds code points, not strings.
pub fn fold(c : Char) -> Char {
  @moonucd.simple_fold(c)
}

///|
/// The full fold of a run of text: `ß` becomes `ss`, `ﬁ` becomes `fi`, and a
/// case-insensitive comparison of two strings is one comparison of these.
///
/// This is what the `f` flag buys over the simple fold: a literal is no longer
/// one code point against one code point, because a single character may stand
/// for two and two for one.
///
/// U+0130 is the one code point where the answer here is not what the
/// references answer. CaseFolding.txt gives it a full mapping to `i` and a
/// combining dot; Python's `re` and the `regex` package both fold it to a plain
/// `i` instead. Those are different texts — `İ` is one character and `i̇` is
/// two, and a lone `i` is neither — so a pattern holding `İ` matches `i̇` here
/// and does not match `i`. The reading is deliberate: folding is a relation
/// between texts, and the Unicode data is what says which texts are the same.
pub fn fold_text(text : StringView) -> String {
  @moonucd.fold(text)
}

///|
/// The full fold of one code point, as text.
///
/// Two of them come back as more than one character — `ß` and `İ` — and the
/// second is the one `re` folds differently; `fold_text` says why.
pub fn fold_code(code : Int32) -> String {
  @moonucd.fold(code.unsafe_to_char().to_string())
}

///|
/// The fold of each code point the matcher has read, kept once it is worked
/// out: a subject revisits its characters, and folding one is a table lookup
/// and a string.
let fold_cache : Map[Int32, String] = Map([])

///|
/// Append the full fold of `code` to `out`.
///
/// The cache is what keeps a folded comparison cheap enough to sit in the
/// matcher: the alternative is building a string per character per attempt.
pub fn fold_into(code : Int32, out : Array[Int32]) -> Unit {
  let folded = match fold_cache.get(code) {
    Some(folded) => folded
    None => {
      let folded = @moonucd.fold(code.unsafe_to_char().to_string())
      fold_cache[code] = folded
      folded
    }
  }
  for c in folded {
    out.push(c.to_int())
  }
}

///|
/// The pair list, kept once it is built: a pattern closes many classes under
/// case, and every one of them reads the same pairs.
let fold_pair_cache : Array[(Int32, Int32)] = []

///|
/// Whether it has been built yet.
let fold_pair_ready : Array[Bool] = [false]

///|
/// The fold pairs both ways, sorted by source — what a class is closed under.
///
/// The code points that change under casefolding are the ones a class grows
/// from, and each of them brings its whole fold class with it, so the pairs
/// come out of the orbit table instead of a walk of the code space.
pub fn fold_pairs() -> Array[(Int32, Int32)] {
  if !fold_pair_ready[0] {
    fold_pair_ready[0] = true
    for (lo, hi) in @moonucd.ChangesWhenCasefolded.ranges() {
      for cp in lo..<(hi + 1) {
        let orbit = @moonucd.fold_orbit(cp.unsafe_to_char())
        for x in orbit {
          for y in orbit {
            if x != y {
              fold_pair_cache.push((x.to_int(), y.to_int()))
            }
          }
        }
      }
    }
  }
  fold_pair_cache.copy()
}
