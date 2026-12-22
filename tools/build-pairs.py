"""Builds ios/Keyboard/pairs.txt: which words follow which (from SymSpell's MIT-licensed bigram list).
usage: build-pairs.py bigram.txt unigram.txt   Format: "word next:score next:score", score = -10*ln P(next|word)."""
import sys, math, collections
vocab = {l.rsplit(' ', 1)[0]: float(l.rsplit(' ', 1)[1]) for l in open('ios/Keyboard/words.txt') if ' ' in l}
tot = sum(vocab.values())
uni = {}
for l in open(sys.argv[2], encoding='utf-8-sig'):
    p = l.split()
    if len(p) == 2: uni[p[0]] = float(p[1])
bad = set("fuck fucking fucked shit bitch cunt dick pussy asshole bastard whore slut nigger nigga fag faggot retard sex porn nude naked xxx teen teens anal gay lesbian sexy tits cock milf hentai".split())
web = set("http www com html org gt lt nbsp amp pdf jpg faq url site page search web online homepage website copyright login".split())
marg = collections.Counter()
for l in open(sys.argv[1], encoding='utf-8-sig'):
    p = l.split()
    if len(p) == 3: marg[p[0]] += float(p[2])
rows = []
for l in open(sys.argv[1], encoding='utf-8-sig'):
    p = l.split()
    if len(p) != 3: continue
    a, b, c = p[0], p[1], float(p[2])
    if a not in vocab or b not in vocab or a not in uni or a in bad or b in bad or a in web or b in web: continue
    if (len(a) == 1 and a not in 'ai') or (len(b) == 1 and b not in 'ai'): continue
    if vocab[a] < 1500 or vocab[b] < 1500: continue          # words people actually say
    pc = min(0.9, c / max(marg[a], 1e8))
    if pc < 1.5 * vocab[b] / tot: continue                    # tells us nothing the word's own frequency doesn't
    rows.append((pc * vocab[a], a, b, pc))
rows.sort(reverse=True)
g = collections.defaultdict(list)
n = 0
for _, a, b, pc in rows:
    if n >= 45000: break
    if len(g[a]) >= 60: continue
    g[a].append((b, round(-10 * math.log(pc)))); n += 1
with open('ios/Keyboard/pairs.txt', 'w') as f:
    for a in sorted(g): f.write(a + ' ' + ' '.join(f'{b}:{s}' for b, s in sorted(g[a], key=lambda t: t[1])) + '\n')
print(len(rows), len(g), 'total', tot)
