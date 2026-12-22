"""Player search that forgives spelling: "mahomez" finds Patrick Mahomes, "chase brwn" finds Chase Brown.

Used only when a plain search finds nothing, so a correct search is never reordered or padded."""
from .daily_drive import norm_name

MIN_FUZZY = 4       # words shorter than this must be right: three letters are close to far too many names


def distance(a, b, limit):
    """Edits between two words (swapping neighbours counts once); limit + 1 as soon as it is past `limit`."""
    if abs(len(a) - len(b)) > limit:
        return limit + 1
    before, prev = None, list(range(len(b) + 1))
    for i, ca in enumerate(a, 1):
        row = [i]
        for j, cb in enumerate(b, 1):
            best = min(prev[j] + 1, row[j - 1] + 1, prev[j - 1] + (ca != cb))
            if i > 1 and j > 1 and ca == b[j - 2] and a[i - 2] == cb:
                best = min(best, before[j - 2] + 1)
            row.append(best)
        if min(row) > limit:
            return limit + 1
        before, prev = prev, row
    return prev[-1]


def word_cost(typed, word):
    """0 when `typed` starts the word, 1-2 for a near miss (an unfinished word counts), None for no match."""
    if word.startswith(typed):
        return 0
    n = len(typed)
    if n < MIN_FUZZY:
        return None
    limit = 2 if n >= 6 else 1
    best = min(distance(typed, w, limit) for w in {word[:n - 1], word[:n], word[:n + 1], word})
    return best if best <= limit else None


def name_cost(typed, words):
    """Lowest total cost of the typed words against consecutive words of the name; None past 2 edits."""
    best = None
    for start in range(len(words) - len(typed) + 1):
        costs = [word_cost(t, w) for t, w in zip(typed, words[start:])]
        if None not in costs and sum(costs) <= 2 and (best is None or sum(costs) < best):
            best = sum(costs)
    return best


def closest(query, names):
    """Positions in `names` that match `query` allowing for spelling, best first."""
    typed = norm_name(query).split()
    if not typed:
        return []
    hits = []
    for i, name in enumerate(names):
        c = name_cost(typed, norm_name(name).split())
        if c is not None:
            hits.append((c, i))
    return [i for _, i in sorted(hits)]
