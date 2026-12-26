// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

///|
/// Prefix trie of explicit code-point sequences backing `StringSet`.
priv struct TrieNode {
  mut terminal : Bool
  children : Array[(Int32, TrieNode)]
}

///|
fn TrieNode::empty() -> TrieNode {
  { terminal: false, children: [], }
}

///|
fn TrieNode::insert(self : TrieNode, cps : Array[Int32]) -> Unit {
  let mut cur = self
  for cp in cps {
    let mut found : TrieNode? = None
    for pair in cur.children {
      if pair.0 == cp {
        found = Some(pair.1)
        break
      }
    }
    match found {
      Some(next) => cur = next
      None => {
        let next = TrieNode::empty()
        cur.children.push((cp, next))
        cur = next
      }
    }
  }
  cur.terminal = true
}

///|
fn TrieNode::match_ends(
  self : TrieNode,
  chars : Array[Int32],
  sp : Int32,
  len : Int32,
  icase : Bool,
  out : Array[Int32],
) -> Unit {
  let mut cur = self
  if cur.terminal {
    out.push(sp)
  }
  let mut pos = sp
  while pos < len {
    let cp = if icase {
      fold(chars[pos].unsafe_to_char()).to_int()
    } else {
      chars[pos]
    }
    let mut next : TrieNode? = None
    for pair in cur.children {
      if pair.0 == cp {
        next = Some(pair.1)
        break
      }
    }
    match next {
      None => break
      Some(node) => {
        pos = pos + 1
        cur = node
        if cur.terminal {
          out.push(pos)
        }
      }
    }
  }
}

///|
fn build_trie(strings : Array[Array[Int32]], icase : Bool) -> TrieNode {
  let root = TrieNode::empty()
  for seq in strings {
    if icase {
      root.insert(seq.map(c => fold(c.unsafe_to_char()).to_int()))
    } else {
      root.insert(seq)
    }
  }
  root
}

///|
fn normalise_seqs(seqs : Array[Array[Int32]]) -> Array[Array[Int32]] {
  let out : Array[Array[Int32]] = []
  for seq in seqs {
    if !out.contains(seq) {
      out.push(seq)
    }
  }
  out
}

///|
fn merge_kinds(
  a : Array[@emoji.EmojiKind],
  b : Array[@emoji.EmojiKind],
) -> Array[@emoji.EmojiKind] {
  let out = a.copy()
  for k in b {
    if !out.contains(k) {
      out.push(k)
    }
  }
  out
}
