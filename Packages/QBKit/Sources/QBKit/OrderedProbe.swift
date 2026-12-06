import Foundation

/// QBB2-14: checks ranked candidates several at a time but answers as if they had been checked one after another:
/// the first candidate in rank order that passes. A better-ranked one still being checked is always waited for, so
/// a faster answer from a lower-ranked link never wins. Once the answer is known the checks left are cancelled.
public enum OrderedProbe {
    /// Index of the first candidate (in rank order) whose `check` passes, nil when none does. At most `limit`
    /// checks run at once; the next candidate starts as soon as one ends.
    public static func firstPassing(count: Int, limit: Int,
                                    _ check: @escaping @Sendable (Int) async -> Bool) async -> Int? {
        guard count > 0 else { return nil }
        let width = max(1, limit)
        return await withTaskGroup(of: (Int, Bool).self) { group in
            var results = [Bool?](repeating: nil, count: count)
            var next = 0
            while next < min(width, count) {
                let i = next
                group.addTask { (i, await check(i)) }
                next += 1
            }
            var decided: Int?
            while let (i, ok) = await group.next() {
                results[i] = ok
                // The best-ranked candidate not known to fail: passed = the answer; not checked yet = keep going.
                var k = 0
                while k < count, results[k] == false { k += 1 }
                if k == count { break }
                if results[k] == true {
                    decided = k
                    break
                }
                if next < count {
                    let j = next
                    group.addTask { (j, await check(j)) }
                    next += 1
                }
            }
            group.cancelAll()
            return decided
        }
    }
}
