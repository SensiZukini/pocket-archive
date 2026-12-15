import sys
from . import catalog_sync, price_sync, asset_audit, data_validation, history_backfill
JOBS = {"catalog-sync": catalog_sync, "price-sync": price_sync, "asset-audit": asset_audit,
        "data-validation": data_validation, "history-backfill": history_backfill}
if len(sys.argv) < 2 or sys.argv[1] not in JOBS:
    print("usage: python -m pa_sync {" + ",".join(JOBS) + "} [options]"); sys.exit(2)
JOBS[sys.argv[1]].main(sys.argv[2:])
