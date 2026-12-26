// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

///|
/// One finalized match span emitted by `StreamMatcher`, in cumulative byte
/// offsets from the start of the stream.
#derive(Eq, Debug)
pub(all) struct StreamMatch {
  start : Int32
  end : Int32
}

///|
pub impl Show for StreamMatch with fn output(self, logger) {
  logger.write_string("StreamMatch(")
  logger.write_string(self.start.to_string())
  logger.write_string("..")
  logger.write_string(self.end.to_string())
  logger.write_string(")")
}

///|
priv struct StreamThread {
  state : Int32
  start : Int32
}

///|
/// Incremental cross-chunk streaming matcher that produces the exact same
/// leftmost-first non-overlapping matches as `BytesPattern::finditer`
/// regardless of how the byte stream is partitioned into chunks.
struct StreamMatcher {
  nfa : @exec.LinearNfa
  mut cur : Array[StreamThread]
  mut best : (Int32, Int32)?
  mut pos : Int32
  mut total_fed : Int32
  mut prev_byte : Int32
  mut buf : Array[Int32]
  mut buf_base : Int32
  mut must_advance : Bool
  mut any_match : Bool
  mut finished : Bool
  visited : Array[Int32]
  mut gen : Int32
}

///|
/// Construct a streaming matcher from a linear `BytesPattern`.
///
/// Raises `UnsupportedLinear` if the pattern requires backtracking.
#callsite(autofill(loc))
pub fn StreamMatcher::new(
  pattern : BytesPattern,
  loc~ : SourceLoc,
) -> StreamMatcher raise @parse.Refused {
  let nfa = match pattern.program.linear_nfa() {
    Some(n) => n
    None => {
      let reason = pattern.program
        .nonlinear_reason()
        .unwrap_or("nfa state budget exceeded")
      raise @parse.UnsupportedLinear(feature=reason, loc=loc.to_string())
    }
  }
  {
    nfa,
    cur: [],
    best: None,
    pos: 0,
    total_fed: 0,
    prev_byte: -1,
    buf: [],
    buf_base: 0,
    must_advance: false,
    any_match: false,
    finished: false,
    visited: Array::make(nfa.state_count(), 0),
    gen: 0,
  }
}

///|
/// Total number of bytes fed into this matcher so far.
pub fn StreamMatcher::offset(self : StreamMatcher) -> Int32 {
  self.total_fed
}

///|
/// Whether at least one match has been finalized so far.
pub fn StreamMatcher::has_match(self : StreamMatcher) -> Bool {
  self.any_match
}

///|
/// Reset the streaming matcher back to byte offset `0` so it can be reused on
/// a fresh stream.
pub fn StreamMatcher::reset(self : StreamMatcher) -> Unit {
  self.cur = []
  self.best = None
  self.pos = 0
  self.total_fed = 0
  self.prev_byte = -1
  self.buf = []
  self.buf_base = 0
  self.must_advance = false
  self.any_match = false
  self.finished = false
  self.gen = self.gen + 1
}

///|
/// Signal end-of-stream and flush any remaining pending matches.
pub fn StreamMatcher::finish(self : StreamMatcher) -> Array[StreamMatch] {
  self.feed(b""[:], eof=true)
}

///|
/// Feed the next `chunk` of bytes into the streaming automaton.
///
/// Set `eof=true` on the final chunk (or call `finish()`) so matches waiting
/// for end-of-stream confirmation can be finalized and emitted.
pub fn StreamMatcher::feed(
  self : StreamMatcher,
  chunk : BytesView,
  eof~ : Bool = false,
) -> Array[StreamMatch] {
  let out : Array[StreamMatch] = []
  if self.finished {
    return out
  }
  for i in 0..<chunk.length() {
    self.buf.push(chunk[i].to_int())
  }
  self.total_fed = self.total_fed + chunk.length()
  while !self.finished {
    let buf_end = self.buf_base + self.buf.length()
    let has_next = self.pos < buf_end
    if !has_next && !eof {
      break
    }
    let next_byte = if has_next {
      self.buf[self.pos - self.buf_base]
    } else {
      -1
    }
    let at_eof = !has_next && eof
    let next_is_last_nl = has_next &&
      next_byte == 10 &&
      self.pos + 1 == buf_end &&
      eof
    if has_next && next_byte == 10 && self.pos + 1 == buf_end && !eof {
      // Wait one byte before evaluating `\n` at end-of-stream for SoftEnd `$`.
      break
    }
    self.step_position(has_next, next_byte, at_eof, next_is_last_nl, eof, out)
  }
  out
}

///|
fn StreamMatcher::step_position(
  self : StreamMatcher,
  has_next : Bool,
  next_byte : Int32,
  at_eof : Bool,
  next_is_last_nl : Bool,
  eof : Bool,
  out : Array[StreamMatch],
) -> Unit {
  let at = self.pos
  self.gen = self.gen + 1
  let expanded : Array[StreamThread] = []
  for t in self.cur {
    self.add_stream_thread(
      expanded,
      t.state,
      t.start,
      at,
      has_next,
      next_byte,
      at_eof,
      next_is_last_nl,
    )
  }
  if self.best is None {
    self.add_stream_thread(
      expanded,
      self.nfa.start,
      at,
      at,
      has_next,
      next_byte,
      at_eof,
      next_is_last_nl,
    )
  }
  let next_cur : Array[StreamThread] = []
  for t in expanded {
    match self.nfa.states[t.state] {
      Match(_) =>
        if !self.must_advance || at > t.start {
          self.best = Some((t.start, at))
          break
        }
      Char(code~, next=nx) =>
        if has_next && next_byte == code {
          next_cur.push({ state: nx, start: t.start, })
        }
      Any(except_newline~, next=nx) =>
        if has_next && (!except_newline || next_byte != 10) {
          next_cur.push({ state: nx, start: t.start, })
        }
      Class(set~, next=nx) =>
        if has_next && set.contains(next_byte) {
          next_cur.push({ state: nx, start: t.start, })
        }
      _ => ()
    }
  }
  match self.best {
    Some((bs, be)) =>
      if next_cur.length() == 0 || at_eof {
        out.push({ start: bs, end: be, })
        self.any_match = true
        self.best = None
        self.cur = []
        if be == bs {
          self.pos = be
          if at_eof && be == self.total_fed {
            self.finished = true
          } else {
            self.must_advance = true
          }
        } else {
          self.pos = be
          self.must_advance = false
        }
        self.sync_prev_and_trim()
      } else {
        self.cur = next_cur
        self.prev_byte = next_byte
        self.pos = at + 1
      }
    None =>
      if self.must_advance && next_cur.length() == 0 {
        self.must_advance = false
        if has_next {
          self.cur = []
          self.prev_byte = next_byte
          self.pos = at + 1
          self.trim_before(self.pos - 1)
        } else {
          self.finished = true
        }
      } else if has_next {
        self.cur = next_cur
        self.prev_byte = next_byte
        self.pos = at + 1
        if next_cur.length() == 0 {
          self.trim_before(self.pos - 1)
        }
      } else if eof {
        self.finished = true
      }
  }
}

///|
fn StreamMatcher::sync_prev_and_trim(self : StreamMatcher) -> Unit {
  if self.pos <= 0 {
    self.prev_byte = -1
  } else {
    let idx = self.pos - 1 - self.buf_base
    if idx >= 0 && idx < self.buf.length() {
      self.prev_byte = self.buf[idx]
    }
  }
  self.trim_before(self.pos - 1)
}

///|
fn StreamMatcher::trim_before(self : StreamMatcher, keep_from : Int32) -> Unit {
  let target = if keep_from < 0 { 0 } else { keep_from }
  let drop = target - self.buf_base
  if drop >= 256 && drop <= self.buf.length() {
    let rem = self.buf.length() - drop
    let next_buf : Array[Int32] = Array::makei(rem, i => self.buf[drop + i])
    self.buf = next_buf
    self.buf_base = target
  }
}

///|
fn StreamMatcher::add_stream_thread(
  self : StreamMatcher,
  out : Array[StreamThread],
  state : Int32,
  start : Int32,
  at : Int32,
  has_next : Bool,
  next_byte : Int32,
  at_eof : Bool,
  next_is_last_nl : Bool,
) -> Unit {
  if self.visited[state] == self.gen {
    return
  }
  self.visited[state] = self.gen
  match self.nfa.states[state] {
    Split(x~, y~) | LoopSplit(x~, y~) => {
      self.add_stream_thread(
        out, x, start, at, has_next, next_byte, at_eof, next_is_last_nl,
      )
      self.add_stream_thread(
        out, y, start, at, has_next, next_byte, at_eof, next_is_last_nl,
      )
    }
    Save(next~, ..) | Keep(next~) =>
      self.add_stream_thread(
        out, next, start, at, has_next, next_byte, at_eof, next_is_last_nl,
      )
    Anchor(kind~, next~) =>
      if eval_stream_anchor(
          kind,
          at,
          self.prev_byte,
          has_next,
          next_byte,
          at_eof,
          next_is_last_nl,
        ) {
        self.add_stream_thread(
          out, next, start, at, has_next, next_byte, at_eof, next_is_last_nl,
        )
      }
    _ => out.push({ state, start, })
  }
}

///|
fn is_ascii_word(b : Int32) -> Bool {
  (b >= 97 && b <= 122) ||
  (b >= 65 && b <= 90) ||
  (b >= 48 && b <= 57) ||
  b == 95
}

///|
fn eval_stream_anchor(
  kind : @exec.AnchorKind,
  at : Int32,
  prev_byte : Int32,
  has_next : Bool,
  next_byte : Int32,
  at_eof : Bool,
  next_is_last_nl : Bool,
) -> Bool {
  let prev_w = prev_byte >= 0 && is_ascii_word(prev_byte)
  let next_w = has_next && is_ascii_word(next_byte)
  let wb = prev_w != next_w
  match kind {
    TextStart | SearchStart => at == 0
    TextEnd => at_eof
    LineStart => at == 0 || prev_byte == 10
    LineEnd => at_eof || (has_next && next_byte == 10)
    SoftEnd => at_eof || next_is_last_nl
    WordBoundary(negate~, ..) => wb != negate
    WordStart => wb && next_w
    WordEnd => wb && prev_w
  }
}
