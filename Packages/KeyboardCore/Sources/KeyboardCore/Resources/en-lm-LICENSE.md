# License and sources of `en_lm.bin`

`en_lm.bin` is a compact static English n-gram language model (unigrams,
bigrams, and entropy-pruned trigrams) restricted strictly to the 50,000-word
vocabulary in `en.txt`. It stores quantized log-probabilities and backoff
weights only; no source sentences are retained.

This notice covers `en_lm.bin` only, not the code that reads it.

## Sources

### Leipzig Corpora Collection

English web corpora (`eng_web_2014_1M` and `eng_web_2012_1M`) from the Leipzig
Corpora Collection (Wortschatz Leipzig, Leipzig University),
<https://wortschatz.uni-leipzig.de>.

- Reference: D. Goldhahn, T. Eckart, U. Quasthoff (2012), *Building Large
  Monolingual Dictionaries at the Leipzig Corpora Collection: From 100 to 200
  Languages*, LREC 2012.
- License: Creative Commons Attribution 4.0 International (CC BY 4.0),
  <https://creativecommons.org/licenses/by/4.0/>.

### Tatoeba

English sentence corpus (`eng_sentences.tsv.bz2`) from Tatoeba,
<https://tatoeba.org>.

- License: Creative Commons Attribution 2.0 France (CC BY 2.0 FR),
  <https://creativecommons.org/licenses/by/2.0/fr/>.

### OPUS OpenSubtitles 2018

Conversational English subtitle text (`OPUS-OpenSubtitles/v2018/mono/en.txt.gz`)
from OPUS (<https://opus.nlpl.eu/OpenSubtitles.php>), derived from
OpenSubtitles (<https://www.opensubtitles.org/>).

- Reference: P. Lison and J. Tiedemann (2016), *OpenSubtitles2016: Extracting
  Large Parallel Corpora from Movie and TV Subtitles*, LREC 2016.

## Changes made

`Tools/english/build_ngram_lm.py` builds `en_lm.bin` reproducibly by:

- tokenizing sentences and splitting on sentence and clause boundaries
- filtering tokens strictly to `en.txt` (mapping each word to its 0-based rank)
- estimating interpolated absolute-discounting n-gram probabilities
- entropy-pruning bigrams and high-gain trigrams to fit within the extension
  size and memory budget, and serializing into the `OKLM` v1 binary format
