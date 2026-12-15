# Image coverage report

Generated 2026-12-15T22:32:39Z by `python -m pa_sync image-repair`. Every number below comes from fetching the exact URL the app loads and validating its bytes.

## English

| | count |
|---|---:|
| Eligible physical cards | 21439 |
| Validated image | 20680 (96.46%) |
| Unresolved | 759 |
| Suspected placeholder / wrong art | 0 |
| Excluded non-physical (TCG Pocket) | 2480 |

Before this repair: 20619 of 21439 cards had an image URL (19810 listed by TCGdex, 809 English fallbacks), 820 had none; the listed URLs were not byte-validated before this repair. After: 20680 validated (+61), 759 unresolved.

By source: pokemontcg 808, tcgdex 19806, tcgdex-cdn 66

Repairs by category: A 68

Unresolved by issue: fallback_host_not_permitted 27, listed_missing 3, no_source 729

Variants: 34888 on cards with a validated image; 9185 are the card's only listed variant (the image is that printing); 25703 share one image across editions/finishes and are labelled "Base-printing image; finish not shown".

Edition stamp check (cards that list a 1st Edition variant): {'1st-edition': 937, 'no-1st-edition-stamp': 2}. 1239 Unlimited/other variants share a 1st Edition image; the app says so on those cards.

Sets with gaps (top 40 of 68; full list in `image_coverage.json`, every card in `image_unresolved_en.csv`):

| set | serie | cards | unresolved | repaired | fallback |
|---|---|---:|---:|---:|---:|
| mep MEP Black Star Promos | me | 119 | 79 | 40 | 0 |
| mfb My First Battle | sv | 34 | 34 | 0 | 0 |
| 30th-c 30th Classic Collection | me | 30 | 30 | 0 | 0 |
| tk-bw-e BW trainer Kit (Excadrill) | tk | 30 | 30 | 0 | 0 |
| tk-bw-z BW trainer Kit (Zoroark) | tk | 30 | 30 | 0 | 0 |
| tk-hs-g HS trainer Kit (Gyarados) | tk | 30 | 30 | 0 | 0 |
| tk-hs-r HS trainer Kit (Raichu) | tk | 30 | 30 | 0 | 0 |
| tk-sm-r SM trainer Kit (Alolan Raichu) | tk | 30 | 30 | 0 | 0 |
| tk-xy-b XY trainer Kit (Bisharp) | tk | 30 | 30 | 0 | 0 |
| tk-xy-latia XY trainer Kit (Latias) | tk | 30 | 30 | 0 | 0 |
| tk-xy-latio XY trainer Kit (Latios) | tk | 30 | 30 | 0 | 0 |
| tk-xy-n XY trainer Kit (Noivern) | tk | 30 | 30 | 0 | 0 |
| tk-xy-p XY trainer Kit (Pikachu Libre) | tk | 30 | 30 | 0 | 0 |
| tk-xy-su XY trainer Kit (Suicune) | tk | 30 | 30 | 0 | 0 |
| tk-xy-sy XY trainer Kit (Sylveon) | tk | 30 | 30 | 0 | 0 |
| tk-xy-w XY trainer Kit (Wigglytuff) | tk | 30 | 30 | 0 | 0 |
| exu Unseen Forces Unown Collection | ex | 28 | 28 | 0 | 0 |
| sve Scarlet & Violet Energy | sv | 24 | 24 | 0 | 0 |
| tk-sm-l SM trainer Kit (Lycanroc) | tk | 18 | 18 | 0 | 0 |
| mee Mega Evolution Energy | me | 16 | 16 | 0 | 0 |
| 2023sv McDonald's Collection 2023 | mc | 15 | 15 | 0 | 0 |
| 2024sv McDonald's Collection 2024 | mc | 15 | 15 | 0 | 0 |
| svp SVP Black Star Promos | sv | 226 | 14 | 19 | 1 |
| 2014xy McDonald's Collection 2014 | mc | 12 | 12 | 0 | 0 |
| 2015xy McDonald's Collection 2015 | mc | 12 | 12 | 0 | 0 |
| 2017sm McDonald's Collection 2017 | mc | 12 | 12 | 0 | 0 |
| 2018sm McDonald's Collection 2018 | mc | 12 | 12 | 0 | 0 |
| tk-dp-m DP trainer Kit (Manaphy) | tk | 12 | 12 | 0 | 0 |
| tk-dp-l DP trainer Kit (Lucario) | tk | 11 | 11 | 0 | 0 |
| ecard2 Aquapolis | ecard | 186 | 8 | 0 | 32 |
| xya Yellow A Alternate | xy | 6 | 6 | 0 | 0 |
| 30th 30th Celebration | me | 161 | 3 | 0 | 0 |
| swshp SWSH Black Star Promos | swsh | 307 | 3 | 0 | 19 |
| xyp XY Black Star Promos | xy | 216 | 3 | 0 | 0 |
| hgssp HGSS Black Star Promos | hgss | 25 | 1 | 0 | 8 |
| miscp Miscellaneous Promos | misc | 1 | 1 | 0 | 0 |
| 2011bw McDonald's Collection 2011 | mc | 12 | 0 | 0 | 12 |
| 2012bw McDonald's Collection 2012 | mc | 12 | 0 | 0 | 12 |
| 2016xy McDonald's Collection 2016 | mc | 12 | 0 | 0 | 12 |
| 2019sm McDonald's Collection 2019 | mc | 12 | 0 | 0 | 12 |

## Japanese

| | count |
|---|---:|
| Eligible physical cards | 13361 |
| Validated image | 7583 (56.75%) |
| Unresolved | 5778 |
| Suspected placeholder / wrong art | 0 |
| Excluded non-physical (TCG Pocket) | 0 |

Before this repair: 4010 of 13361 cards had an image URL (4010 listed by TCGdex), 9351 had none; the listed URLs were not byte-validated before this repair. After: 7583 validated (+3573), 5778 unresolved.

By source: tcgdex 4010, tcgdex-cdn 3573

Repairs by category: A 3577

Unresolved by issue: ja_no_license 5778

Variants: 8601 on cards with a validated image; 6821 are the card's only listed variant (the image is that printing); 1780 share one image across editions/finishes and are labelled "Base-printing image; finish not shown".

Sets with gaps (top 40 of 93; full list in `image_coverage.json`, every card in `image_unresolved_ja.csv`):

| set | serie | cards | unresolved | repaired | fallback |
|---|---|---:|---:|---:|---:|
| MC スタートデッキ100 バトルコレクション | M | 774 | 774 | 0 | 0 |
| SV-P スカーレット&バイオレット プロモカード | SV | 288 | 288 | 0 | 0 |
| M2a MEGAドリームex | M | 250 | 250 | 0 | 0 |
| M6a 30th CELEBRATION | M | 176 | 176 | 0 | 0 |
| SV11W ホワイトフレア | SV | 174 | 174 | 0 | 0 |
| SV11B ブラックボルト | SV | 174 | 173 | 1 | 0 |
| VS1 ポケモンカード★VS | VS | 143 | 143 | 0 | 0 |
| M-P メガ プロモカード | M | 132 | 132 | 0 | 0 |
| E1 基本拡張パック | e | 128 | 128 | 0 | 0 |
| SM4p GXバトルブースト | SM | 125 | 125 | 0 | 0 |
| M5 アビスアイ | M | 118 | 118 | 0 | 0 |
| M3 ムニキスゼロ | M | 117 | 117 | 0 | 0 |
| M2 インフェルノX | M | 116 | 116 | 0 | 0 |
| M6 ストームエメラルダ | M | 113 | 113 | 0 | 0 |
| neo4 闇、そして光へ... | neo | 113 | 113 | 0 | 0 |
| PCG4 金の空、銀の海 | PCG | 106 | 106 | 0 | 0 |
| PMCG1 拡張パック | PMCG | 102 | 102 | 0 | 0 |
| PMCG6 闇からの挑戦 | PMCG | 98 | 98 | 0 | 0 |
| PMCG5 リーダーズスタジアム | PMCG | 96 | 96 | 0 | 0 |
| neo1 金、銀、新世界へ... | neo | 96 | 96 | 0 | 0 |
| E2 地図にない町 | e | 92 | 92 | 0 | 0 |
| M1L メガブレイブ | M | 92 | 92 | 0 | 0 |
| E4 裂けた大地 | e | 91 | 91 | 0 | 0 |
| E5 神秘なる山 | e | 91 | 91 | 0 | 0 |
| E3 海からの風 | e | 90 | 90 | 0 | 0 |
| PCG5 まぼろしの森 | PCG | 86 | 86 | 0 | 0 |
| PCG6 ホロンの研究塔 | PCG | 86 | 86 | 0 | 0 |
| PCG3 ロケット団の逆襲 | PCG | 85 | 85 | 0 | 0 |
| PCG1 伝説の飛翔 | PCG | 82 | 82 | 0 | 0 |
| PCG2 蒼空の激突 | PCG | 82 | 82 | 0 | 0 |
| SM3p ひかる伝説 | SM | 82 | 82 | 0 | 0 |
| PCG8 きせきの結晶 | PCG | 75 | 75 | 0 | 0 |
| SM10a ジージーエンド | SM | 69 | 69 | 0 | 0 |
| PCG9 さいはての攻防 | PCG | 68 | 68 | 0 | 0 |
| SM1p サン＆ムーン | SM | 68 | 68 | 0 | 0 |
| PMCG4 ロケット団 | PMCG | 65 | 65 | 0 | 0 |
| SM2p 新たなる試練の向こう | SM | 65 | 65 | 0 | 0 |
| SM5p ウルトラフォース | SM | 63 | 63 | 0 | 0 |
| SM2K キミを待つ島々 | SM | 61 | 61 | 0 | 0 |
| BW8a ラセンフォース | BW | 58 | 58 | 0 | 0 |
