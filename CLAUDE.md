# Pocket Archive: project instructions

A SwiftUI iOS 17 app (XcodeGen, SwiftData) for collectors of **physical** English and Japanese Pokémon cards.
The backend is Supabase plus scheduled GitHub Actions jobs (`sync/`). There is no self-managed server.

## Ground rules (product truth)
- Physical cards only. Pokémon TCG Pocket is excluded by series/set metadata (`tcgp`) and never by a
  "Pocket" keyword: the Japanese physical game is ポケットモンスターカードゲーム.
- Never fabricate prices, history, sales, alternatives, probabilities or images. Show missing data as missing.
- Variants come only from the catalog's `variants_detailed`. They are never an edition × finish product.
- Private data (holdings, lists, photos) is owner-only (RLS). Never put user data in repo JSON.
- No secrets in the app bundle: only the public Supabase URL and anon key. Service credentials live in
  the GitHub secret `SUPABASE_DB_URL`, used only by scheduled jobs. Never log secrets.

## Where things are
- `DESIGN.md`: design source of truth. Tokens and components are in `PocketArchive/Sources/Theme.swift`.
- `docs/IMAGES.md`: one image resolver and manifest; never substitute another printing, language or edition.
- `docs/ARCHITECTURE.md`, `docs/PROVIDERS.md`, `docs/SETUP.md`, `docs/ACCEPTANCE.md`, `docs/REPAIR_LEDGER.md`.
- `docs/TOOLING.md`: which external skills/repos were adopted and how (reference notes, not runtime deps).

## Commands
- Build the IPA: push to `main` (workflow "Build unsigned IPA"). Project: `xcodegen generate`.
- App tests and screenshots: workflow "Simulator screenshots" (unit tests in `PocketArchiveTests`, UI tour in
  `PocketArchiveUITests`).
- Backend tests (local): `PGURL=... python -m unittest discover -s sync/tests -v` and
  `python supabase/tests/test_isolation.py`.
- Image audit/repair (full catalog, resumable): `cd sync && python -m pa_sync image-repair --details --ptcg <pokemon-tcg-data> --cardcorpus <cardcorpus-dataset>/v1 --write-outputs`;
  then `python -m pa_sync edition-stamp --state ../.cache/image_state.sqlite` and `python -m pa_sync ja-refs --ptcgdb <PTCG-database>`.
  Before/after report: `python -m pa_sync image-recovery --before <git ref>`. Source register: `docs/SOURCES.md`.
  A candidate image is shown only after identity checks (`sync/pa_sync/cardcorpus.py`); never relax them to raise coverage.
- Curated app data (artwork groups, printings, connecting art, cameos, logos, artist thumbnails, English names
  for Japanese cards): `cd sync && python -m pa_sync curated --cardcorpus <cardcorpus-dataset>/v1`. Cameo and
  correction records are hand-reviewed in `data/curation/`; only `status: verified` ships. See `docs/CURATED.md`.
- Context pack for review: `npx repomix@1.19.0` (config in `repomix.config.json`; excludes secrets and images).

## Working method (adapted from obra/superpowers and multica-ai/andrej-karpathy-skills; see docs/TOOLING.md)
1. Find the root cause before fixing. Reproduce the bug with a test where you can.
2. Keep changes surgical and the code simple. Do not refactor unrelated code.
3. Verify before you claim it is done: run the command that proves it and read its output.
   CI compile success is not UI proof. A screenshot is not catalog proof.
4. Design changes: follow DESIGN.md, then check the result on the simulator screenshots.
