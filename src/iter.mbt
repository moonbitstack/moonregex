// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

///|
/// All non-overlapping matches, as `findall` at the module level.
pub fn Pattern::findall(
  self : Pattern,
  text : String,
  group~ : Group = Whole,
  overlapped~ : Bool = false,
  pos~ : Int32 = 0,
  endpos~ : Int32 = -1,
  limit~ : Int32 = 10000000,
) -> Array[String?] raise @parse.Refused {
  let ng = self.groups()
  if group is Whole && ng >= 2 {
    raise @parse.Ambiguous(groups=ng)
  }
  let use_group = if group is Whole {
    if ng == 0 {
      Whole
    } else {
      Num(n=1)
    }
  } else {
    group
  }
  let out : Array[String?] = []
  for m in self.walk(text, pos~, endpos~, overlapped~, limit~) {
    out.push(
      match m.group(use_group) {
        None => Some("")
        Some(g) => Some(g)
      },
    )
  }
  out
}

///|
/// Lazily yield every match as a `Match` object without upfront full-scan
/// allocation, as `finditer` at the module level.
pub fn Pattern::finditer(
  self : Pattern,
  text : String,
  pos~ : Int32 = 0,
  endpos~ : Int32 = -1,
  overlapped~ : Bool = false,
  limit~ : Int32 = 10000000,
) -> Iter[Match] {
  let can_lazy_str = self.program.supports_lazy_str() &&
    !overlapped &&
    !(self.config.policy is Backtrack) &&
    !self.partial &&
    pos == 0 &&
    endpos < 0
  let u_end = text.length()
  let mut u_cur : Int32 = 0
  let mut cp_cur : Int32 = 0
  let mut decoded : Array[Int32]? = None
  let mut start_cp : Int32 = 0
  let mut end_cp : Int32 = 0
  let mut p : Int32 = 0
  let mut must_advance = false
  let mut done = false
  let eff_lim = self.eff_limit(limit)
  let mode = self.config.policy.to_mode()
  let cache = self.config.limits.dfa_cache_bytes
  let rlim = self.config.limits.recursion_limit
  Iter(() => {
    if done {
      return None
    }
    if can_lazy_str && decoded is None && !must_advance {
      if u_cur > u_end {
        done = true
        return None
      }
      match
        self.program.search_lazy_str(
          text,
          u_cur,
          cp_cur,
          u_end,
          dfa_cache_bytes=cache,
        ) {
        None => {
          done = true
          return None
        }
        Some((res, next_u, next_cp)) => {
          let m = Match::{
            pattern: self,
            text,
            result: res,
            pos: 0,
            endpos: -1,
          }
          if res.end == res.start {
            if self.dialect is @parse.Ecma262 {
              if next_u >= u_end {
                done = true
              } else {
                u_cur = utf16_advance_one(text, next_u, u_end)
                cp_cur = next_cp + 1
              }
            } else {
              u_cur = next_u
              cp_cur = next_cp
              p = next_cp
              must_advance = true
            }
          } else {
            u_cur = next_u
            cp_cur = next_cp
          }
          return Some(m)
        }
      }
    }
    let chars = match decoded {
      Some(c) => c
      None => {
        let c = @exec.to_code_points(text)
        let n = c.length()
        start_cp = if pos < 0 { 0 } else if pos > n { n } else { pos }
        end_cp = if endpos < 0 { n } else if endpos > n { n } else { endpos }
        if !must_advance {
          p = start_cp
        }
        decoded = Some(c)
        c
      }
    }
    while p <= end_cp {
      let res = self.program.search_codes(
        chars,
        pos=p,
        end=end_cp,
        limit=eff_lim,
        must_advance~,
        partial=self.partial,
        mode~,
        dfa_cache_bytes=cache,
        recursion_limit=rlim,
      ) catch {
        _ => {
          done = true
          return None
        }
      }
      match res {
        None =>
          if must_advance {
            must_advance = false
            p = p + 1
          } else {
            done = true
            return None
          }
        Some(r) => {
          let m = Match::{
            pattern: self,
            text,
            result: r,
            pos: start_cp,
            endpos: end_cp,
          }
          if r.partial {
            done = true
          } else if overlapped {
            p = r.start + 1
            must_advance = false
          } else if r.end == r.start {
            if self.dialect is @parse.Ecma262 {
              p = r.end + 1
              must_advance = false
            } else {
              p = r.end
              must_advance = true
            }
          } else {
            p = r.end
            must_advance = false
          }
          return Some(m)
        }
      }
    }
    done = true
    None
  })
}

///|
fn Pattern::walk(
  self : Pattern,
  text : String,
  pos~ : Int32 = 0,
  endpos~ : Int32 = -1,
  overlapped~ : Bool = false,
  limit~ : Int32 = 10000000,
) -> Array[Match] raise @parse.Refused {
  let out : Array[Match] = []
  let chars = @exec.to_code_points(text)
  let n = chars.length()
  let start = if pos < 0 { 0 } else if pos > n { n } else { pos }
  let end = if endpos < 0 { n } else if endpos > n { n } else { endpos }
  let eff_lim = self.eff_limit(limit)
  let mode = self.config.policy.to_mode()
  let cache = self.config.limits.dfa_cache_bytes
  let rlim = self.config.limits.recursion_limit
  let mut p = start
  let mut must_advance = false
  while p <= end {
    match
      self.program.search_codes(
        chars,
        pos=p,
        end~,
        limit=eff_lim,
        must_advance~,
        partial=self.partial,
        mode~,
        dfa_cache_bytes=cache,
        recursion_limit=rlim,
      ) {
      None =>
        if must_advance {
          must_advance = false
          p = p + 1
        } else {
          break
        }
      Some(r) => {
        let m = Match::{
          pattern: self,
          text,
          result: r,
          pos: start,
          endpos: end,
        }
        out.push(m)
        if r.partial {
          break
        }
        if overlapped {
          p = r.start + 1
          must_advance = false
        } else if r.end == r.start {
          if self.dialect is @parse.Ecma262 {
            p = r.end + 1
            must_advance = false
          } else {
            p = r.end
            must_advance = true
          }
        } else {
          p = r.end
          must_advance = false
        }
      }
    }
  }
  out
}

///|
/// Split `text` on the pattern, as `split` at the module level.
pub fn Pattern::split(
  self : Pattern,
  text : String,
  maxsplit~ : Int32 = 0,
  pos~ : Int32 = 0,
  endpos~ : Int32 = -1,
  limit~ : Int32 = 10000000,
) -> Array[String?] raise @parse.Refused {
  let ng = self.groups()
  let (start, end) = region(text, pos, endpos)
  let out : Array[String?] = []
  let mut last = start
  let mut count = 0
  for m in self.walk(text, pos~, endpos~, overlapped=false, limit~) {
    if maxsplit != 0 && count >= maxsplit {
      break
    }
    out.push(Some(slice_cp(text, last, m.start(0))))
    for g = 1; g <= ng; g = g + 1 {
      out.push(m.group(Num(n=g)))
    }
    last = m.end(0)
    count += 1
  }
  out.push(Some(slice_cp(text, last, end)))
  out
}

///|
/// Lazily split `text` on the pattern, yielding parts and captured groups on
/// demand as `Iter[String?]`.
pub fn Pattern::splititer(
  self : Pattern,
  text : String,
  maxsplit~ : Int32 = 0,
  pos~ : Int32 = 0,
  endpos~ : Int32 = -1,
  limit~ : Int32 = 10000000,
) -> Iter[String?] {
  let ng = self.groups()
  let (start, end) = region(text, pos, endpos)
  let matches = self.finditer(text, pos~, endpos~, overlapped=false, limit~)
  let queue : Array[String?] = []
  let mut q_idx = 0
  let mut last = start
  let mut count = 0
  let mut emitted_tail = false
  Iter(() => {
    if q_idx < queue.length() {
      let item = queue[q_idx]
      q_idx += 1
      return Some(item)
    }
    if emitted_tail {
      return None
    }
    queue.clear()
    q_idx = 0
    if maxsplit != 0 && count >= maxsplit {
      emitted_tail = true
      return Some(Some(slice_cp(text, last, end)))
    }
    match matches.next() {
      None => {
        emitted_tail = true
        Some(Some(slice_cp(text, last, end)))
      }
      Some(m) => {
        let head = Some(slice_cp(text, last, m.result.start))
        for g = 1; g <= ng; g = g + 1 {
          let span = m.result.spans[g]
          if span.0 < 0 {
            queue.push(None)
          } else {
            queue.push(Some(slice_cp(text, span.0, span.1)))
          }
        }
        last = m.result.end
        count += 1
        Some(head)
      }
    }
  })
}
