// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

///|
/// Open input protocol enabling regular expression execution over arbitrary
/// linear sequences (`BytesView`, `Bytes`, `StringView`, `String`, ropes,
/// ring buffers, or custom user carriers) without forcing transcoding.
pub(open) trait Haystack {
  /// Total length in native index units.
  fn haystack_len(Self) -> Int32
  /// Read the next code point or byte starting at `offset`, returning
  /// `(unit_value, next_offset)` or `None` at the end.
  fn haystack_next(Self, Int32) -> (Int32, Int32)?
  /// Read the previous code point or byte ending at `offset`, returning
  /// `(unit_value, prev_offset)` or `None` at the beginning.
  fn haystack_prev(Self, Int32) -> (Int32, Int32)?
}

///|
pub impl Haystack for BytesView with fn haystack_len(self) {
  self.length()
}

///|
pub impl Haystack for BytesView with fn haystack_next(self, offset) {
  if offset < 0 || offset >= self.length() {
    None
  } else {
    Some((self[offset].to_int(), offset + 1))
  }
}

///|
pub impl Haystack for BytesView with fn haystack_prev(self, offset) {
  if offset <= 0 || offset > self.length() {
    None
  } else {
    Some((self[offset - 1].to_int(), offset - 1))
  }
}

///|
pub impl Haystack for Bytes with fn haystack_len(self) {
  self.length()
}

///|
pub impl Haystack for Bytes with fn haystack_next(self, offset) {
  if offset < 0 || offset >= self.length() {
    None
  } else {
    Some((self[offset].to_int(), offset + 1))
  }
}

///|
pub impl Haystack for Bytes with fn haystack_prev(self, offset) {
  if offset <= 0 || offset > self.length() {
    None
  } else {
    Some((self[offset - 1].to_int(), offset - 1))
  }
}

///|
pub impl Haystack for StringView with fn haystack_len(self) {
  self.length()
}

///|
pub impl Haystack for StringView with fn haystack_next(self, offset) {
  let n = self.length()
  if offset < 0 || offset >= n {
    return None
  }
  let u = self.at(offset).to_int()
  if u >= 0xD800 && u <= 0xDBFF && offset + 1 < n {
    let lo = self.at(offset + 1).to_int()
    if lo >= 0xDC00 && lo <= 0xDFFF {
      let cp = 0x10000 + ((u - 0xD800) << 10) + (lo - 0xDC00)
      return Some((cp, offset + 2))
    }
  }
  Some((u, offset + 1))
}

///|
pub impl Haystack for StringView with fn haystack_prev(self, offset) {
  let n = self.length()
  if offset <= 0 || offset > n {
    return None
  }
  let u = self.at(offset - 1).to_int()
  if u >= 0xDC00 && u <= 0xDFFF && offset - 2 >= 0 {
    let hi = self.at(offset - 2).to_int()
    if hi >= 0xD800 && hi <= 0xDBFF {
      let cp = 0x10000 + ((hi - 0xD800) << 10) + (u - 0xDC00)
      return Some((cp, offset - 2))
    }
  }
  Some((u, offset - 1))
}

///|
pub impl Haystack for String with fn haystack_len(self) {
  self.length()
}

///|
pub impl Haystack for String with fn haystack_next(self, offset) {
  Haystack::haystack_next(self[:], offset)
}

///|
pub impl Haystack for String with fn haystack_prev(self, offset) {
  Haystack::haystack_prev(self[:], offset)
}

///|
/// Materialize a `Haystack` into `(units, offsets)` where `offsets[i]` is the
/// native index of `units[i]` and `offsets[units.length()] == haystack_len`.
pub fn[H : Haystack] decode_haystack(hay : H) -> (Array[Int32], Array[Int32]) {
  let units : Array[Int32] = []
  let offsets : Array[Int32] = []
  let mut idx : Int32 = 0
  while true {
    match hay.haystack_next(idx) {
      None => break
      Some((unit, next)) => {
        offsets.push(idx)
        units.push(unit)
        if next <= idx {
          break
        }
        idx = next
      }
    }
  }
  offsets.push(idx)
  (units, offsets)
}
