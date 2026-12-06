# Fonts

`NotoSansKR-Regular.otf`: Noto Sans CJK KR Regular (Google / Adobe, SIL Open
Font License 1.1, `OFL.txt`), subset to Latin, punctuation, arrows, shapes
(★ ☆ ·), Hangul jamo and all 11,172 Hangul syllables, so every Korean UI
string renders the same on every PC without the system's fonts.

Regenerate (fonttools):

    pyftsubset NotoSansCJK-Regular.ttc --font-number=1 \
      --unicodes='U+0020-007E,U+00A0-00FF,U+2000-206F,U+2190-21FF,U+2200-22FF,U+2500-25FF,U+2600-26FF,U+3000-303F,U+3130-318F,U+AC00-D7A3,U+FF00-FFEF' \
      --layout-features='*' --output-file=NotoSansKR-Regular.otf
