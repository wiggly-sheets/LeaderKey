import Foundation

enum CheatsheetSearch {
  static let maxResults = 100
  static let maxFuzzyResults = 50

  struct Result: Equatable, Identifiable {
    let item: ActionOrGroup
    let path: [String]
    let highlights: [Range<Int>]

    init(item: ActionOrGroup, path: [String], highlights: [Range<Int>] = []) {
      self.item = item
      self.path = path
      self.highlights = highlights
    }

    var id: UUID { item.uiid }
  }

  static func results(
    in root: Group,
    query: String,
    limit: Int = maxResults
  ) -> [Result] {
    guard limit > 0 else { return [] }
    let normalizedQuery = FuzzyMatcher.normalizeQuery(query)
    if normalizedQuery.isEmpty {
      // Empty query matches every entry in document order with no highlights.
      // Cap the walk at `limit` so later entries are never visited.
      return flatten(root, limit: limit).map { Result(item: $0.item, path: $0.path) }
    }
    let entries = flatten(root)
    let exact = exactResults(in: entries, query: normalizedQuery, limit: limit)

    guard normalizedQuery.count > 1, exact.count < limit
    else { return exact }

    let tokens = normalizedQuery.split(separator: " ").map(String.init)
    let fuzzy = fuzzyResults(
      entries: entries,
      tokens: tokens,
      limit: min(maxFuzzyResults, limit - exact.count),
      excluding: Set(exact.map(\.id)))
    return exact + fuzzy
  }

  /// One node of the search tree. Flattened once per search so the exact and
  /// fuzzy passes share one tree walk. Only the item, its key path and its
  /// ancestor labels are stored; field strings are built on demand by
  /// whichever pass actually visits the entry.
  private struct Entry {
    let item: ActionOrGroup
    let path: [String]
    let ancestorLabels: [String]

    var displayName: String { item.item.displayName }

    /// Raw strings the exact substring pass tests (labels, keys, value, ancestors).
    var exactFields: [String] {
      switch item {
      case .action(let action):
        return
          [
            action.key,
            action.key.flatMap(KeyMaps.glyph),
            action.label,
            Optional(action.displayName),
            action.value,
          ].compactMap { $0 } + ancestorLabels
      case .group(let group):
        return
          [
            group.key,
            group.key.flatMap(KeyMaps.glyph),
            group.label,
            Optional(group.displayName),
          ].compactMap { $0 } + ancestorLabels
      }
    }

    /// Weighted fields the fuzzy pass scores; higher weight means a stronger signal.
    var fuzzyFields: [(text: String, weight: Double)] {
      let groupPath = ancestorLabels.joined(separator: " ")
      switch item {
      case .action(let action):
        return [
          (action.label ?? "", 1.0),
          (action.key ?? "", 0.8),
          (action.displayName, 0.6),
          (action.value, 0.4),
          (groupPath, 0.3),
        ]
      case .group(let group):
        return [
          (group.label ?? "", 1.0),
          (group.key ?? "", 0.8),
          (group.displayName, 0.6),
          (groupPath, 0.3),
        ]
      }
    }
  }

  private static func flatten(_ root: Group, limit: Int? = nil) -> [Entry] {
    var entries: [Entry] = []

    func walk(_ group: Group, ancestorKeys: [String], ancestorLabels: [String]) {
      for item in group.actions {
        if let limit, entries.count >= limit { return }
        let key = item.item.key ?? ""
        let path = key.isEmpty ? ancestorKeys : ancestorKeys + [key]

        entries.append(Entry(item: item, path: path, ancestorLabels: ancestorLabels))

        if case .group(let child) = item {
          if let limit, entries.count >= limit { return }
          let labels = ancestorLabels + [child.label, child.displayName].compactMap { $0 }
          walk(child, ancestorKeys: path, ancestorLabels: labels)
        }
      }
    }

    walk(root, ancestorKeys: [], ancestorLabels: [])
    return entries
  }

  private static func exactResults(
    in entries: [Entry],
    query: String,
    limit: Int
  ) -> [Result] {
    let tokens = query.split(separator: " ").map(String.init)
    var rows: [Result] = []

    for entry in entries {
      if rows.count >= limit { break }
      guard matches(entry.exactFields, query: query) else { continue }
      rows.append(
        Result(
          item: entry.item, path: entry.path,
          highlights: highlights(in: entry.displayName, tokens: tokens)))
    }

    return rows
  }

  private static func fuzzyResults(
    entries: [Entry],
    tokens: [String],
    limit: Int,
    excluding: Set<UUID>
  ) -> [Result] {
    var candidates: [(entry: Entry, score: Int, order: Int)] = []
    var best = 0
    let normalizedTokens = tokens.map(FuzzyMatcher.normalizeQuery)

    for (order, entry) in entries.enumerated() {
      if excluding.contains(entry.item.uiid) { continue }

      let normalizedFields = entry.fuzzyFields.compactMap {
        field -> (text: String, weight: Double)? in
        guard !field.text.isEmpty else { return nil }
        return (FuzzyMatcher.normalize(field.text), field.weight)
      }
      guard
        let score = fuzzyScore(normalizedFields: normalizedFields, normalizedTokens: normalizedTokens),
        score > 0
      else { continue }

      candidates.append((entry: entry, score: score, order: order))
      best = max(best, score)
    }

    guard best > 0 else { return [] }
    let threshold = Double(best) * 0.25

    return
      candidates
      .filter { Double($0.score) >= threshold }
      .sorted {
        if $0.score != $1.score { return $0.score > $1.score }
        return $0.order < $1.order
      }
      .prefix(limit)
      .map { candidate in
        Result(
          item: candidate.entry.item,
          path: candidate.entry.path,
          highlights: highlights(in: candidate.entry.displayName, tokens: tokens))
      }
  }

  private static func fuzzyScore(
    normalizedFields: [(text: String, weight: Double)],
    normalizedTokens: [String]
  ) -> Int? {
    var total = 0
    for normalizedToken in normalizedTokens {
      var best = 0.0
      for field in normalizedFields {
        guard
          let match = FuzzyMatcher.score(
            normalizedCandidate: field.text, normalizedQuery: normalizedToken),
          match.score > 0
        else { continue }
        best = max(best, Double(match.score) * field.weight)
      }
      guard best > 0 else { return nil }
      total += Int(best.rounded())
    }
    return total
  }

  private static func matches(_ fields: [String], query: String) -> Bool {
    if query.isEmpty { return true }
    let options: String.CompareOptions = [.caseInsensitive, .diacriticInsensitive]
    return fields.contains {
      $0.range(of: query, options: options, locale: .current) != nil
    }
  }

  private static func highlights(in text: String, tokens: [String]) -> [Range<Int>] {
    FuzzyMatcher.mergedRanges(
      tokens.flatMap { token in
        FuzzyMatcher.score(text, query: token)?.ranges ?? []
      })
  }
}
