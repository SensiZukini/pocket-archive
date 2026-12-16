# Image source register (December 2026)

How each candidate image source was evaluated for the cards TCGdex has no image for. Sources are ranked by
**exact matches actually recovered and validated**, not by advertised catalog size. "Tested" means requests
were made from this project's job environment; "not tested" says why. Measured recovery numbers are in
`docs/reports/image_coverage.md` and `docs/reports/image_recovery.md`.

A source's software or data licence is not a licence to the card artwork (© The Pokémon Company, Nintendo,
Creatures, GAME FREAK; older cards Wizards of the Coast). The app shows images only from hosts that invite
applications to use their image URLs, the same footing as TCGdex. No access control is bypassed, nothing is
scraped against a site's terms, and no image archive is committed to Git.

## Integrated

| # | Source | Access | Tested coverage of our gaps | Upstream / overlap | Resolution | Terms / permission basis | Cost, limits |
|---|---|---|---|---|---|---|---|
| 8 | **TCGdex** API + `assets.tcgdex.net` | Open API, no key | Primary source; still re-checked every run (a populated `image` field is not trusted: the job fetches the file) | Own scans and community | 245×337 low, 600×825 high | Open API intended for apps | Paced 10 req/s |
| 9 | **pokemon-tcg-data** + `images.pokemontcg.io` | Git metadata + image host | English fallback only, same set + number + name. Its newest 993 images moved to Scrydex (not used) and some URLs 404 (recorded per card) | pokemontcg.io / Scrydex | 734×1024 | Developer API, MIT metadata | Paced 6 req/s |
| 1 | **CardCorpus** dataset + `img.cardcorpus.com` | Git dataset (CC BY 4.0) with a TCGdex id crosswalk; pictures by id, no key | Crosswalk covered 6,535 of the 6,537 cards without an image. Measured: **6,378 accepted** (753 EN, 5,625 JA) after identity rules and byte validation; 157 held for review; 0 rejected; 0 failed validation; 0 duplicate files | Compiled from 19 sources, each field compared | 240/480/960 px AVIF | Dataset CC BY 4.0 with attribution ("Card data and pictures from CardCorpus"); its docs say to fetch single pictures from the image host and use the Hugging Face archive for bulk; artwork rights stay with the owners | Paced 4 req/s, one request per candidate; no bulk download |
| 10 | **type-null/PTCG-database** | Git (MIT code) | Identity only: official Japanese card ids for 9,745 reference links | pokemon-card.com | n/a | Code MIT; images not licensed | Offline |
| 12 | **pokemon-card.com** | Public pages | Reference link on 2,880 still-missing Japanese cards | Official | n/a | Notice refuses reproduction | Links only, never embedded or mirrored |

## Evaluated, not integrated

| # | Source | Status | Why / what would unblock it |
|---|---|---|---|
| 2 | Scrydex | Docs and terms read. Its image guidance allows app use, caching and self-hosting, with the user responsible for copyright compliance | Needs a paid account and API key (credits). The earlier "restricted" status came from two facts: `images.scrydex.com` was not on this environment's network allowlist, and the app had no Scrydex account. With CardCorpus covering the gaps it is not needed today. To add it: create an account, store `SCRYDEX_API_KEY` and `SCRYDEX_TEAM_ID` as GitHub Actions secrets, and allow `api.scrydex.com` + `images.scrydex.com` |
| 3 | PokéWallet | Docs read. Free tier 100 req/hour with a key; images endpoint authenticated | Needs `POKEWALLET_API_KEY`. Its documented language fallback means the returned image's language must be checked; untested without a key |
| 4 | CardShowData | Docs and terms read. Images may be cached and rehosted; image URLs can be null while syncing | Free tier is for "development and evaluation only", so production use needs a paid tier and key |
| 5 | CardTrader | Not tested | Authenticated API; useful as an id crosswalk, not as a language-exact image source |
| 6 | TCGPriceAPI | Not tested | Host not allowed in this environment; overlap with other sources unknown |
| 7 | TCGTracking Open TCG API | Not tested | Host not allowed; Pokémon image coverage unverified |
| 11 | PCG Search | Card list page fetched (old Japanese eras: PMCG, neo, VS, web, e, ADV, PCG) | Useful to cross-check old Japanese identities; no image licence. Not needed for the gaps CardCorpus resolves |
| 13 | PkmnCards | Terms read | Its terms say "You may not scrape PkmnCards". Not used |
| 14 | Pokumon | Terms read | No reuse licence; `robots.txt` disallows `/api/` and `/bulk/`. Not used |
| 15 | Bulbagarden Archives | Returns 403 to automated requests | Per-file licences vary; a wiki's text licence is not an artwork licence |
| 16–24 | Poképédia, PokéCardex, Limitless, TCG Collector, Serebii, Pokéos, TCDB, Side Quest Live, Poké Card Lists | Not tested (hosts not allowed here) except Limitless (terms read: Japanese images come from pokemon-card.com and malie.io, no reuse licence) | Candidates for identity cross-checks on any card that stays in review |
| 25–30 | Retailers (TCG Republic, Fuji Card Shop, ENNDAL GAMES, Hareruya 2, Suruga-ya, Otachu) | Not tested | Product photos for identity and edition evidence only; not an image licence |
| 31–34 | Pojo, MUUSEO, PSA registry, PTCG Image Atlas | Not tested | Reference evidence only; the Atlas is a discovery list, not a host |

Not image providers: JustTCG (serves no images), TradingCardAPI (image library reported empty), GitHub
downloaders (not an independent source). Pokellector requires written permission for automated retrieval.

## Credentials (for sources that need them)

None of the integrated sources needs a key. If a keyed provider is added later:

1. Create the account with the provider and read its current terms for app use of images.
2. Add the key as a **GitHub Actions secret** (Settings › Secrets and variables › Actions), for example
   `SCRYDEX_API_KEY`. Never put it in the app, a manifest, a report or a log; `common.scrub` already strips
   `key=`/`token=` query values from anything the jobs print.
3. Reference it only in the `repair` job's `env:` in `.github/workflows/image-repair.yml`.
4. Allow the provider's API and image hosts in the job environment's network settings.
5. Add a resolver step after CardCorpus that returns a candidate for `cardcorpus.assess`-style identity
   checks; a provider's success response is never taken as proof of language or variant.
