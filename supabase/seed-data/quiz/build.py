"""Quiz Against the Sea bank (migration 077). Prints the INSERT; options are
shuffled deterministically per question so answers spread over A–D.
Run: python3 build.py > out.sql   |   python3 build.py --json > bank.json"""
import hashlib, json, random, sys
from sea_nature import Q as SEA
from words_books import Q as WORDS
from world_history import Q as WORLD
from food_music_art import Q as ART

TOPICS = {'sea_nature': SEA, 'words_books': WORDS, 'world_history': WORLD, 'food_music_art': ART}

def rows():
    seen = set()
    for topic, qs in TOPICS.items():
        for q, right, *wrong in qs:
            assert q not in seen, q
            seen.add(q)
            opts = [right, *wrong]
            assert len(set(opts)) == 4, q
            rnd = random.Random(hashlib.sha256(q.encode()).hexdigest())
            rnd.shuffle(opts)
            yield topic, q, opts, opts.index(right)

if __name__ == '__main__':
    all_rows = list(rows())
    if '--json' in sys.argv:
        print(json.dumps([{'topic': t, 'q': q, 'options': o, 'answer': a} for t, q, o, a in all_rows], ensure_ascii=False))
    else:
        dq = lambda s: '$q$' + s + '$q$'
        vals = [f"  ({dq(t)}, {dq(q)}, ARRAY[{', '.join(dq(x) for x in o)}], {a})" for t, q, o, a in all_rows]
        print('INSERT INTO public.quiz_questions (topic, body, options, answer) VALUES\n' + ',\n'.join(vals) + ';')
