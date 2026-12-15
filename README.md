# Pocket Archive

A native SwiftUI iPhone app for collecting English and Japanese Pokémon TCG cards: browse every series and set, track ownership by variant and condition, work through a Pokédex of caught species, build master-set lists and wishlists, scan cards with on-device OCR, arrange 9-pocket binders, and print A4/Letter binder placeholder PDFs at true card size.

Japanese cards get a "Find this card in Japan" block with search links for Mercari, Yahoo Auctions, Yahoo Flea Market and more.

## Data
- Cards, sets, images, prices: [TCGdex](https://tcgdex.dev) (open source API)
- Pokédex species and sprites: [PokéAPI](https://pokeapi.co)

Unofficial fan project. Pokémon and card images are © their respective owners.

## Build
Every push to `main` runs `.github/workflows/build-ipa.yml` on a macOS runner (XcodeGen + Xcode 16) and publishes an **unsigned** IPA as a GitHub release. Sign it with your own tool before installing.

Requires iOS 17+.
