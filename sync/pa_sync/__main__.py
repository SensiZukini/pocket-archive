import sys
from . import catalog_sync, price_sync, asset_audit, data_validation, history_backfill, image_repair, ja_refs, edition_stamp, image_recovery, curated
JOBS = {"catalog-sync": catalog_sync, "price-sync": price_sync, "asset-audit": asset_audit,
        "data-validation": data_validation, "history-backfill": history_backfill,
        "image-repair": image_repair, "ja-refs": ja_refs,
        "edition-stamp": edition_stamp, "image-recovery": image_recovery, "curated": curated}
if len(sys.argv) < 2 or sys.argv[1] not in JOBS:
    print("usage: python -m pa_sync {" + ",".join(JOBS) + "} [options]"); sys.exit(2)
JOBS[sys.argv[1]].main(sys.argv[2:])
