# Pocket Archive

A native SwiftUI iPhone app for collectors of **physical** English and Japanese Pokémon cards. It has six tabs: Explore (catalogs, Pokédex, printing explorer, finish guide, card-show mode), Collection (value chart, quality center, upgrades, missing-card planner, Binder Studio), Scan (manual-capture scanner that analyses only the card inside the outline, with review and receipts), Artists, Lists and Profile (accounts, settings, data status, image health).

Editions, finishes and stamps are separate variants, taken from the catalog's own variant list. TCG Pocket (digital) cards are excluded. Missing images, prices and history are shown as missing, never invented. Japanese cards get links to Japanese marketplaces.

- Design: [DESIGN.md](DESIGN.md) · Architecture: [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md) · Setup/runbook: [docs/SETUP.md](docs/SETUP.md)
- Providers: [docs/PROVIDERS.md](docs/PROVIDERS.md) · Acceptance tests: [docs/ACCEPTANCE.md](docs/ACCEPTANCE.md) · Repairs: [docs/REPAIR_LEDGER.md](docs/REPAIR_LEDGER.md)

## Data
- Cards, sets, images, prices: [TCGdex](https://tcgdex.dev) (open source API)
- Pokédex species and sprites: [PokéAPI](https://pokeapi.co)

Unofficial fan project. Pokémon and card images are © their respective owners.

## Build
Every push to `main` runs `.github/workflows/build-ipa.yml` on a macOS runner (XcodeGen + Xcode 16) and publishes an **unsigned** IPA as a GitHub release. Sign it with your own tool before installing.

Requires iOS 17+. Accounts and shared price history need a free Supabase project (optional; see docs/SETUP.md). Without one, the app runs in guest mode on the device.

Card images: see `docs/IMAGES.md` and the measured coverage in `docs/reports/image_coverage.md` (English 21,437 of 21,439 and Japanese 13,215 of 13,361 physical cards have a validated, identity-checked image of the exact printing; 146 candidates await review and 2 cards have no source, each listed with its cause and next action). Curated content (connecting art, cameos, logos, English names for Japanese cards): `docs/CURATED.md`.
