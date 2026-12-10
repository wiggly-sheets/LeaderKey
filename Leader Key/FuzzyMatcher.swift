import Foundation

enum FuzzyMatcher {
  // Scoring weights. Values are pinned by tests and by the ranking users see, so change them
  // only together with a deliberate ranking change.
  private static let exactMatchScore = 100  // whole candidate equals the query
  private static let substringMatchScore = 50  // candidate contains the query
  private static let wholeCandidateBonus = 100  // one-character candidate matched exactly
  private static let consecutiveBonus = 10  // per adjacent matched pair
  private static let maxGapPenalty = 20  // scattered matches stop losing score at this gap
  private static let wordStartBonus = 8  // match starts a word
  private static let firstCharacterBonus = 20  // match starts the candidate

  static func score(
    _ candidate: String,
    query: String
  ) -> (score: Int, ranges: [Range<Int>])? {
    score(
      normalizedCandidate: normalize(candidate),
      normalizedQuery: normalizeQuery(query))
  }

  static func normalizeQuery(_ query: String) -> String {
    let collapsed = query.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    return normalize(collapsed)
  }

  static func normalize(_ text: String) -> String {
    text.map { folded($0) }.joined()
  }

  /// Folds one character for case- and diacritic-insensitive matching. Folding per character
  /// keeps normalize() and originalRanges() working from the same unit.
  private static func folded(_ character: Character) -> String {
    String(character)
      .folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
      .lowercased()
  }

  static func score(
    normalizedCandidate: String,
    normalizedQuery: String
  ) -> (score: Int, ranges: [Range<Int>])? {
    let candidate = Array(normalizedCandidate)
    let query = Array(normalizedQuery)
    guard !query.isEmpty, query.count <= candidate.count else { return nil }

    if query.count == 1 {
      guard let index = candidate.firstIndex(of: query[0]) else { return nil }
      var score = substringMatchScore + positionalScore(candidate, positions: [index])
      if candidate.count == 1 { score += wholeCandidateBonus }
      return (score, ranges(for: [index]))
    }

    if candidate == query {
      let positions = Array(0..<query.count)
      return (
        exactMatchScore + positionalScore(candidate, positions: positions), ranges(for: positions)
      )
    }

    if let range = normalizedCandidate.range(of: normalizedQuery) {
      let start = normalizedCandidate.distance(
        from: normalizedCandidate.startIndex, to: range.lowerBound)
      let positions = Array(start..<(start + query.count))
      return (
        substringMatchScore + positionalScore(candidate, positions: positions),
        ranges(for: positions)
      )
    }

    var positions: [Int] = []
    var queryIndex = 0
    for (index, character) in candidate.enumerated() {
      if character == query[queryIndex] {
        positions.append(index)
        queryIndex += 1
        if queryIndex == query.count { break }
      }
    }
    guard queryIndex == query.count else { return nil }

    return (positionalScore(candidate, positions: positions), ranges(for: positions))
  }

  static func originalRanges(
    in text: String,
    normalizedRanges: [Range<Int>]
  ) -> [Range<String.Index>] {
    guard !normalizedRanges.isEmpty else { return [] }

    // Each original character owns one entry per normalized character it folded into, so a
    // normalized index maps straight back to the character the user actually typed.
    var indexMap: [Int] = []
    indexMap.reserveCapacity(text.count)
    for (index, character) in text.enumerated() {
      indexMap.append(contentsOf: repeatElement(index, count: folded(character).count))
    }

    var ranges: [Range<String.Index>] = []
    for range in normalizedRanges {
      guard !range.isEmpty, range.lowerBound >= 0, range.upperBound <= indexMap.count
      else { continue }

      let startOffset = indexMap[range.lowerBound]
      let endOffset = indexMap[range.upperBound - 1] + 1
      let start = text.index(text.startIndex, offsetBy: startOffset)
      let end = text.index(text.startIndex, offsetBy: endOffset)
      ranges.append(start..<end)
    }

    return mergedRanges(ranges)
  }

  /// Sorts and coalesces overlapping or touching ranges. The single merge used by scoring,
  /// cheatsheet highlights and original-index mapping.
  static func mergedRanges<Bound: Comparable>(_ ranges: [Range<Bound>]) -> [Range<Bound>] {
    var merged: [Range<Bound>] = []
    for range in ranges.sorted(by: { $0.lowerBound < $1.lowerBound }) {
      if let last = merged.last, range.lowerBound <= last.upperBound {
        merged[merged.count - 1] = last.lowerBound..<max(last.upperBound, range.upperBound)
      } else {
        merged.append(range)
      }
    }
    return merged
  }

  private static func positionalScore(_ candidate: [Character], positions: [Int]) -> Int {
    var score = 0
    for (matchIndex, position) in positions.enumerated() {
      if matchIndex > 0 {
        let gap = position - positions[matchIndex - 1] - 1
        if gap == 0 {
          score += consecutiveBonus
        } else {
          score -= min(gap, maxGapPenalty)
        }
      }
      if position == 0 || isSeparator(candidate[position - 1]) {
        score += wordStartBonus
      }
    }
    if positions.first == 0 { score += firstCharacterBonus }
    return score
  }

  private static func isSeparator(_ character: Character) -> Bool {
    !character.isLetter && !character.isNumber
  }

  private static func ranges(for positions: [Int]) -> [Range<Int>] {
    mergedRanges(positions.map { $0..<($0 + 1) })
  }
}
