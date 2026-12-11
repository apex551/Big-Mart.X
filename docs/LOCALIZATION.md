# Big Mart.X localization plan

The product's canonical language is English (`en`); Persian (`fa`) is the second priority and must use RTL layout. The following 55 language choices are the intended language menu, not a claim that all 55 translations are already complete.

| # | Locale | Language |
|---:|---|---|
| 1 | en | English |
| 2 | fa | فارسی |
| 3 | ar | العربية |
| 4 | de | Deutsch |
| 5 | fr | Français |
| 6 | es | Español |
| 7 | pt | Português |
| 8 | ru | Русский |
| 9 | zh-CN | 简体中文 |
| 10 | zh-TW | 繁體中文 |
| 11 | ja | 日本語 |
| 12 | ko | 한국어 |
| 13 | tr | Türkçe |
| 14 | it | Italiano |
| 15 | nl | Nederlands |
| 16 | pl | Polski |
| 17 | uk | Українська |
| 18 | hi | हिन्दी |
| 19 | bn | বাংলা |
| 20 | ur | اردو |
| 21 | id | Bahasa Indonesia |
| 22 | ms | Bahasa Melayu |
| 23 | th | ไทย |
| 24 | vi | Tiếng Việt |
| 25 | fil | Filipino |
| 26 | sv | Svenska |
| 27 | no | Norsk |
| 28 | da | Dansk |
| 29 | fi | Suomi |
| 30 | el | Ελληνικά |
| 31 | he | עברית |
| 32 | cs | Čeština |
| 33 | sk | Slovenčina |
| 34 | hu | Magyar |
| 35 | ro | Română |
| 36 | bg | Български |
| 37 | hr | Hrvatski |
| 38 | sr | Српски |
| 39 | sl | Slovenščina |
| 40 | et | Eesti |
| 41 | lv | Latviešu |
| 42 | lt | Lietuvių |
| 43 | is | Íslenska |
| 44 | ga | Gaeilge |
| 45 | ca | Català |
| 46 | eu | Euskara |
| 47 | gl | Galego |
| 48 | sw | Kiswahili |
| 49 | am | አማርኛ |
| 50 | ta | தமிழ் |
| 51 | te | తెలుగు |
| 52 | mr | मराठी |
| 53 | gu | ગુજરાતી |
| 54 | pa | ਪੰਜਾਬੀ |
| 55 | az | Azərbaycanca |

## Completion requirements

- Store interface strings in locale dictionaries; do not translate user-generated game titles or chat messages automatically.
- Complete English first, then Persian with correct RTL direction, number/date/currency formatting, and tested mixed-script layouts.
- Translate navigation, account flows, checkout, seller tools, moderation notices, policies, and error messages before marking a locale available.
- Do not use an unreviewed machine translation for payment, refund, privacy, safety, or copyright notices.
- A language should appear as selectable only when its required strings are complete and reviewed. Until then, it may appear as “coming soon”.
