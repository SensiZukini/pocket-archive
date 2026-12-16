# Image coverage report

Generated 2026-12-16T04:08:03Z by `python -m pa_sync image-repair`. Every number below comes from fetching the exact URL the app loads and validating its bytes.

## English

| | count |
|---|---:|
| Eligible physical cards | 21439 |
| Validated image | 21437 (99.99%) |
| Unresolved | 1 |
| Candidate awaiting identity review | 1 |
| Suspected placeholder / wrong art | 0 |
| Excluded non-physical (TCG Pocket) | 2480 |

Coverage dashboard (separate states; never summed into one "complete" figure):

| state | cards |
|---|---:|
| exact verified | 21437 |
| awaiting identity review | 1 |
| reference page only | 0 |
| permission unresolved | 0 |
| deferred rate limited | 0 |
| broken url | 0 |
| rejected candidate | 0 |
| no source | 1 |

Variant level (on cards with a verified image): 9855 variants are the printing's only listed variant, so the image is that exact variant; 25952 variants share their printing's base image and are labelled "Base-printing image; finish not shown" (not counted as exact variant scans).

By era: | era | exact verified | awaiting identity review | reference page only | permission unresolved | deferred rate limited | broken url | rejected candidate | no source |
|---|---:|---:|---:|---:|---:|---:|---:|---:|
| base | 494 | 0 | 0 | 0 | 0 | 0 | 0 | 0 |
| bw | 1437 | 0 | 0 | 0 | 0 | 0 | 0 | 0 |
| col | 106 | 0 | 0 | 0 | 0 | 0 | 0 | 0 |
| dp | 900 | 0 | 0 | 0 | 0 | 0 | 0 | 0 |
| ecard | 542 | 0 | 0 | 0 | 0 | 0 | 0 | 0 |
| ex | 1727 | 0 | 0 | 0 | 0 | 0 | 0 | 0 |
| gym | 264 | 0 | 0 | 0 | 0 | 0 | 0 | 0 |
| hgss | 439 | 0 | 0 | 0 | 0 | 0 | 0 | 0 |
| lc | 110 | 0 | 0 | 0 | 0 | 0 | 0 | 0 |
| mc | 166 | 0 | 0 | 0 | 0 | 0 | 0 | 0 |
| me | 1444 | 1 | 0 | 0 | 0 | 0 | 0 | 1 |
| misc | 1 | 0 | 0 | 0 | 0 | 0 | 0 | 0 |
| neo | 383 | 0 | 0 | 0 | 0 | 0 | 0 | 0 |
| pl | 533 | 0 | 0 | 0 | 0 | 0 | 0 | 0 |
| pop | 193 | 0 | 0 | 0 | 0 | 0 | 0 | 0 |
| sm | 2918 | 0 | 0 | 0 | 0 | 0 | 0 | 0 |
| sv | 3698 | 0 | 0 | 0 | 0 | 0 | 0 | 0 |
| swsh | 3675 | 0 | 0 | 0 | 0 | 0 | 0 | 0 |
| tk | 475 | 0 | 0 | 0 | 0 | 0 | 0 | 0 |
| xy | 1932 | 0 | 0 | 0 | 0 | 0 | 0 | 0 |

Before this repair: 20619 of 21439 cards had an image URL (19810 listed by TCGdex, 809 English fallbacks), 820 had none; the listed URLs were not byte-validated before this repair. After: 21437 validated (+818), 1 unresolved.

By source: cardcorpus 753, manual 4, pokemontcg 808, tcgdex 19806, tcgdex-cdn 66

Repairs by category: A 68, C 753, manual 4

Unresolved by issue: identity_review 1, no_source 1

Variants: 35807 on cards with a validated image; 9855 are the card's only listed variant (the image is that printing); 25952 share one image across editions/finishes and are labelled "Base-printing image; finish not shown".

Edition stamp check (cards that list a 1st Edition variant): {'1st-edition': 937, 'no-1st-edition-stamp': 2}. 1239 Unlimited/other variants share a 1st Edition image; the app says so on those cards.

Sets with gaps (top 40 of 68; full list in `image_coverage.json`, every card in `image_unresolved_en.csv`):

| set | serie | cards | unresolved | repaired | fallback |
|---|---|---:|---:|---:|---:|
| 30th-c 30th Classic Collection | me | 30 | 1 | 2 | 27 |
| mep MEP Black Star Promos | me | 119 | 1 | 40 | 78 |
| 2011bw McDonald's Collection 2011 | mc | 12 | 0 | 0 | 12 |
| 2012bw McDonald's Collection 2012 | mc | 12 | 0 | 0 | 12 |
| 2014xy McDonald's Collection 2014 | mc | 12 | 0 | 0 | 12 |
| 2015xy McDonald's Collection 2015 | mc | 12 | 0 | 0 | 12 |
| 2016xy McDonald's Collection 2016 | mc | 12 | 0 | 0 | 12 |
| 2017sm McDonald's Collection 2017 | mc | 12 | 0 | 0 | 12 |
| 2018sm McDonald's Collection 2018 | mc | 12 | 0 | 0 | 12 |
| 2019sm McDonald's Collection 2019 | mc | 12 | 0 | 0 | 12 |
| 2021swsh McDonald's Collection 2021 | mc | 25 | 0 | 0 | 25 |
| 2022swsh McDonald's Collection 2022 | mc | 15 | 0 | 0 | 15 |
| 2023sv McDonald's Collection 2023 | mc | 15 | 0 | 0 | 15 |
| 2024sv McDonald's Collection 2024 | mc | 15 | 0 | 0 | 15 |
| 30th 30th Celebration | me | 161 | 0 | 0 | 3 |
| bog Best of game | ecard | 9 | 0 | 0 | 9 |
| bwp BW Black Star Promos | bw | 101 | 0 | 0 | 3 |
| cel25 Celebrations | swsh | 25 | 0 | 0 | 1 |
| cel25cc Celebrations Classic Collection | swsh | 25 | 0 | 0 | 25 |
| dc1 Double Crisis | xy | 34 | 0 | 0 | 1 |
| ecard2 Aquapolis | ecard | 186 | 0 | 0 | 40 |
| ecard3 Skyridge | ecard | 182 | 0 | 0 | 32 |
| ex5.5 Poké Card Creator Pack | ex | 5 | 0 | 5 | 0 |
| exu Unseen Forces Unown Collection | ex | 28 | 0 | 0 | 28 |
| hgssp HGSS Black Star Promos | hgss | 25 | 0 | 0 | 9 |
| mee Mega Evolution Energy | me | 16 | 0 | 0 | 16 |
| mfb My First Battle | sv | 34 | 0 | 2 | 32 |
| miscp Miscellaneous Promos | misc | 1 | 0 | 0 | 1 |
| pl2 Rising Rivals | pl | 120 | 0 | 0 | 1 |
| pop6 POP Series 6 | pop | 17 | 0 | 0 | 2 |
| sm10 Unbroken Bonds | sm | 235 | 0 | 0 | 1 |
| sm2 Guardians Rising | sm | 169 | 0 | 0 | 1 |
| sm3.5 Shining Legends | sm | 78 | 0 | 2 | 76 |
| sm6 Forbidden Light | sm | 146 | 0 | 0 | 6 |
| sm7.5 Dragon Majesty | sm | 78 | 0 | 0 | 78 |
| smp SM Black Star Promos | sm | 248 | 0 | 0 | 67 |
| sve Scarlet & Violet Energy | sv | 24 | 0 | 0 | 24 |
| svp SVP Black Star Promos | sv | 226 | 0 | 19 | 15 |
| swsh10tg Astral Radiance Trainer Gallery | swsh | 30 | 0 | 0 | 30 |
| swsh11tg Lost Origin Trainer Gallery | swsh | 30 | 0 | 0 | 30 |

## Japanese

| | count |
|---|---:|
| Eligible physical cards | 13361 |
| Validated image | 13215 (98.91%) |
| Unresolved | 1 |
| Candidate awaiting identity review | 145 |
| Suspected placeholder / wrong art | 0 |
| Excluded non-physical (TCG Pocket) | 0 |

Coverage dashboard (separate states; never summed into one "complete" figure):

| state | cards |
|---|---:|
| exact verified | 13215 |
| awaiting identity review | 145 |
| reference page only | 0 |
| permission unresolved | 0 |
| deferred rate limited | 0 |
| broken url | 0 |
| rejected candidate | 0 |
| no source | 1 |

Variant level (on cards with a verified image): 10688 variants are the printing's only listed variant, so the image is that exact variant; 5572 variants share their printing's base image and are labelled "Base-printing image; finish not shown" (not counted as exact variant scans).

By era: | era | exact verified | awaiting identity review | reference page only | permission unresolved | deferred rate limited | broken url | rejected candidate | no source |
|---|---:|---:|---:|---:|---:|---:|---:|---:|
| ADV | 55 | 0 | 0 | 0 | 0 | 0 | 0 | 0 |
| BW | 58 | 0 | 0 | 0 | 0 | 0 | 0 | 0 |
| M | 2171 | 0 | 0 | 0 | 0 | 0 | 0 | 0 |
| PCG | 704 | 18 | 0 | 0 | 0 | 0 | 0 | 0 |
| PMCG | 410 | 47 | 0 | 0 | 0 | 0 | 0 | 0 |
| S | 1975 | 0 | 0 | 0 | 0 | 0 | 0 | 0 |
| SM | 3139 | 0 | 0 | 0 | 0 | 0 | 0 | 0 |
| SV | 3718 | 0 | 0 | 0 | 0 | 0 | 0 | 0 |
| VS | 141 | 2 | 0 | 0 | 0 | 0 | 0 | 0 |
| XY | 61 | 0 | 0 | 0 | 0 | 0 | 0 | 0 |
| e | 483 | 9 | 0 | 0 | 0 | 0 | 0 | 0 |
| neo | 253 | 69 | 0 | 0 | 0 | 0 | 0 | 1 |
| web | 47 | 0 | 0 | 0 | 0 | 0 | 0 | 0 |

Before this repair: 4010 of 13361 cards had an image URL (4010 listed by TCGdex), 9351 had none; the listed URLs were not byte-validated before this repair. After: 13215 validated (+9205), 1 unresolved.

By source: cardcorpus 5625, manual 9, tcgdex 4010, tcgdex-cdn 3571

Repairs by category: A 3575, C 5625, manual 9

Unresolved by issue: identity_review 145, ja_no_license 1

Variants: 16260 on cards with a validated image; 10688 are the card's only listed variant (the image is that printing); 5572 share one image across editions/finishes and are labelled "Base-printing image; finish not shown".

Edition stamp check (cards that list a 1st Edition variant): {'1st-edition': 1502, 'no-1st-edition-stamp': 46}. 2602 Unlimited/other variants share a 1st Edition image; the app says so on those cards.

Sets with gaps (top 40 of 93; full list in `image_coverage.json`, every card in `image_unresolved_ja.csv`):

| set | serie | cards | unresolved | repaired | fallback |
|---|---|---:|---:|---:|---:|
| neo4 闇、そして光へ... | neo | 113 | 30 | 0 | 83 |
| neo1 金、銀、新世界へ... | neo | 96 | 21 | 0 | 75 |
| PMCG5 リーダーズスタジアム | PMCG | 96 | 18 | 0 | 78 |
| PMCG1 拡張パック | PMCG | 102 | 16 | 0 | 86 |
| PMCG6 闇からの挑戦 | PMCG | 98 | 12 | 0 | 86 |
| neo2 遺跡をこえて... | neo | 57 | 11 | 0 | 46 |
| neo3 めざめる伝説 | neo | 57 | 8 | 0 | 49 |
| PCG2 蒼空の激突 | PCG | 82 | 4 | 0 | 78 |
| PCG6 ホロンの研究塔 | PCG | 86 | 4 | 0 | 82 |
| E2 地図にない町 | e | 92 | 3 | 0 | 89 |
| E3 海からの風 | e | 90 | 3 | 0 | 87 |
| E5 神秘なる山 | e | 91 | 3 | 0 | 88 |
| PCG3 ロケット団の逆襲 | PCG | 85 | 2 | 0 | 83 |
| PCG4 金の空、銀の海 | PCG | 106 | 2 | 0 | 104 |
| PCG7 ホロンの幻影 | PCG | 52 | 2 | 0 | 50 |
| PCG9 さいはての攻防 | PCG | 68 | 2 | 0 | 66 |
| VS1 ポケモンカード★VS | VS | 143 | 2 | 0 | 141 |
| PCG5 まぼろしの森 | PCG | 86 | 1 | 0 | 85 |
| PCG8 きせきの結晶 | PCG | 75 | 1 | 0 | 74 |
| PMCG3 化石の秘密 | PMCG | 48 | 1 | 0 | 47 |
| ADV1 拡張パック | ADV | 55 | 0 | 0 | 55 |
| BW8a ラセンフォース | BW | 58 | 0 | 0 | 58 |
| CP1 マグマ団VSアクア団 ダブルクライシス | XY | 34 | 0 | 0 | 34 |
| CP2 伝説キラコレクション | XY | 27 | 0 | 0 | 27 |
| E1 基本拡張パック | e | 128 | 0 | 0 | 128 |
| E4 裂けた大地 | e | 91 | 0 | 1 | 90 |
| M-P メガ プロモカード | M | 132 | 0 | 0 | 132 |
| M1L メガブレイブ | M | 92 | 0 | 0 | 92 |
| M1S メガシンフォニア | M | 92 | 0 | 92 | 0 |
| M2 インフェルノX | M | 116 | 0 | 0 | 116 |
| M2a MEGAドリームex | M | 250 | 0 | 0 | 250 |
| M3 ムニキスゼロ | M | 117 | 0 | 0 | 117 |
| M4 ニンジャスピナー | M | 120 | 0 | 120 | 0 |
| M5 アビスアイ | M | 118 | 0 | 0 | 118 |
| M6 ストームエメラルダ | M | 113 | 0 | 0 | 113 |
| M6a 30th CELEBRATION | M | 176 | 0 | 0 | 176 |
| MBG スターターセットMEGA メガゲンガーex | M | 22 | 0 | 0 | 22 |
| MC スタートデッキ100 バトルコレクション | M | 774 | 0 | 0 | 774 |
| MF 30th CELEBRATION プレミアムデッキセット エーフィ・ブラッキー | M | 49 | 0 | 0 | 49 |
| PCG1 伝説の飛翔 | PCG | 82 | 0 | 0 | 82 |
