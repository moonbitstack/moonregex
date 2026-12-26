// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

///|
struct ChunkedRope {
  chunks : Array[Bytes]
  total : Int32
}

///|
fn ChunkedRope::new(chunks : Array[Bytes]) -> ChunkedRope {
  let mut total = 0
  for c in chunks {
    total = total + c.length()
  }
  { chunks, total, }
}

///|
impl @bytes.Haystack for ChunkedRope with fn haystack_len(self) {
  self.total
}

///|
impl @bytes.Haystack for ChunkedRope with fn haystack_next(self, offset) {
  if offset < 0 || offset >= self.total {
    return None
  }
  let mut rem = offset
  for c in self.chunks {
    if rem < c.length() {
      return Some((c[rem].to_int(), offset + 1))
    }
    rem = rem - c.length()
  }
  None
}

///|
impl @bytes.Haystack for ChunkedRope with fn haystack_prev(self, offset) {
  if offset <= 0 || offset > self.total {
    return None
  }
  let mut rem = offset - 1
  for c in self.chunks {
    if rem < c.length() {
      return Some((c[rem].to_int(), offset - 1))
    }
    rem = rem - c.length()
  }
  None
}

///|
test "BytesPattern matches arbitrary non-UTF-8 binary payloads" {
  let raw = b"\x00\xff\xfe\x80\x81MAGIC\xde\xad\xbe\xef\x00"
  let p = @bytes.BytesPattern::compile(
    "(?-u)\\xff\\xfe([\\x80-\\xff]+)MAGIC(\\xde\\xad)",
  )
  assert_true(p.is_linear())
  let m = p.search(raw[:]).unwrap()
  assert_eq(m.span(), (1, 12))
  assert_eq(m.group(group=1).unwrap(), b"\x80\x81"[:])
  assert_eq(m[2].unwrap(), b"\xde\xad"[:])
  assert_eq(m.before(), b"\x00"[:])
  assert_eq(m.after(), b"\xbe\xef\x00"[:])
  assert_true(p.is_match(raw[:]))
  assert_true(p.prefix(raw[:], pos=1) is Some(_))
  assert_true(p.prefix(raw[:], pos=0) is None)
  let full_p = @bytes.BytesPattern::compile("[\\x00-\\xff]+")
  assert_true(full_p.full(raw[:]) is Some(_))
}

///|
test "BytesPattern finditer and custom Haystack trait" {
  let p = @bytes.BytesPattern::compile("[0-9]+")
  let hits = p.finditer(b"a12b345c6"[:]).collect()
  assert_eq(hits.length(), 3)
  assert_eq(hits[0].content(), b"12"[:])
  assert_eq(hits[1].content(), b"345"[:])
  assert_eq(hits[2].content(), b"6"[:])

  // Custom non-contiguous Haystack carrier (ChunkedRope)
  let rope = ChunkedRope::new([b"hel", b"lo ", b"42", b"99!"])
  assert_eq(p.search_haystack(rope), Some((6, 10)))

  // Built-in StringView Haystack with astral emoji code points
  let sv : StringView = "hi😀99"[:]
  assert_eq(p.search_haystack(sv), Some((4, 6)))
}

///|
test "StreamMatcher matches identically across arbitrary chunk splits" {
  let payload = b"hello 123 world 4567 abc_89 end"
  let cases = ["[a-z]+", "[0-9]+", "\\b[a-z]+\\b", "^hello", "end$", "ab|a"]
  for pat_src in cases {
    let pat = @bytes.BytesPattern::compile(pat_src)
    let expected : Array[@bytes.StreamMatch] = []
    for m in pat.finditer(payload[:]) {
      expected.push({ start: m.start(), end: m.end(), })
    }
    // Check chunk sizes 1, 2, 3, 5, 7, 13, and whole buffer
    let sizes = [1, 2, 3, 5, 7, 13, payload.length()]
    for sz in sizes {
      let sm = pat.stream()
      let got : Array[@bytes.StreamMatch] = []
      let mut i = 0
      while i < payload.length() {
        let stop = if i + sz < payload.length() {
          i + sz
        } else {
          payload.length()
        }
        for m in sm.feed(payload[i:stop], eof=false) {
          got.push(m)
        }
        i = stop
      }
      for m in sm.finish() {
        got.push(m)
      }
      assert_eq(got, expected)
      assert_eq(sm.offset(), payload.length())
      assert_eq(sm.has_match(), expected.length() > 0)
    }
  }
}

///|
test "StreamMatcher handles empty chunks, binary bytes, and reset" {
  let pat = @bytes.BytesPattern::compile("(?-u)\\xff\\x00+\\xfe")
  let sm = pat.stream()
  let got : Array[@bytes.StreamMatch] = []
  let chunks : Array[Bytes] = [b"", b"\x01\xff", b"\x00", b"", b"\x00\xfe\x02"]
  for c in chunks {
    for m in sm.feed(c[:], eof=false) {
      got.push(m)
    }
  }
  for m in sm.finish() {
    got.push(m)
  }
  assert_eq(got, [{ start: 1, end: 5, }])
  sm.reset()
  assert_eq(sm.offset(), 0)
  assert_false(sm.has_match())
  assert_eq(sm.feed(b"\xff\x00\xfe"[:], eof=true), [{ start: 0, end: 3, }])
}
