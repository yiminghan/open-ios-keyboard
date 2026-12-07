# License and sources of `en.txt`

`en.txt`, the English word list, is licensed under the Creative Commons
Attribution-ShareAlike 4.0 International license (CC BY-SA 4.0):
<https://creativecommons.org/licenses/by-sa/4.0/>

This license covers `en.txt` only, not the code that reads it.

## What it is made from

### wordfreq

The words and their order come from the English "large" word list of wordfreq
3.1.1 by Robyn Speer, <https://github.com/rspeer/wordfreq>. wordfreq's data
files are redistributable under CC BY-SA 4.0.

wordfreq's data is itself drawn from these sources:

- Google Books Ngrams, <http://books.google.com/ngrams>, and Google Books
  Syntactic Ngrams
- The Leeds Internet Corpus, from the University of Leeds Centre for
  Translation Studies, <http://corpus.leeds.ac.uk/list.html>
- Wikipedia, the free encyclopedia, <http://www.wikipedia.org>
- ParaCrawl, a multilingual web crawl, <https://paracrawl.eu>
- OPUS OpenSubtitles 2018, <http://opus.nlpl.eu/OpenSubtitles.php>, whose data
  originates from the OpenSubtitles project, <http://www.opensubtitles.org/>
- The SUBTLEX word lists (SUBTLEX-US, SUBTLEX-UK and others), created by Marc
  Brysbaert et al. SUBTLEX is freely available data:
  <http://crr.ugent.be/programs-data/subtitle-frequencies>
- Statistics about words commonly used on Twitter, collected by wordfreq's
  author

### SCOWL

Which words are kept, and how they are capitalized, comes from the SCOWL
Hunspell en_US dictionary, version 2026.02.25, <https://wordlist.aspell.net>.

Copyright 2000-2026 by Kevin Atkinson

Permission to use, copy, modify, distribute, and sell any part of SCOWLv2, or
word lists created from it, is hereby granted without fee, provided that the
above copyright notice appears in all copies and that both the above
copyright notice and this notice appear in supporting documentation.  Kevin
Atkinson makes no representations about the suitability of this database for
any purpose.  It is provided "as is" without express or implied warranty.

The dictionary's affix rules derive from Geoff Kuenning's Ispell:
Copyright 1993, Geoff Kuenning, Granada Hills, CA. All rights reserved.

## Changes made

`Tools/make_word_list.py` at the top of this repository builds `en.txt`. It
takes wordfreq's words in order of frequency and:

- drops any that is not a word in the SCOWL dictionary, which removes numbers,
  typos, foreign words and British spellings
- drops any that the dictionary marks as offensive
- drops one-letter words other than "a" and "I"
- spells each word with the capitals the dictionary gives it, since wordfreq is
  all lowercase
- keeps the first 50,000 and leaves out the frequency values, so only the
  order remains
