#!/usr/bin/env python3
"""Check our installer settings against Calamares' own rules (its schema files).

  check-installer-config.py <calamares source folder>

A wrong setting can stay hidden until someone has the hardware that uses it
(one only broke installs to an SSD), so the ISO build runs this every time.
"""
import sys
from pathlib import Path
import jsonschema, yaml

rules = Path(sys.argv[1]) / "src/modules"
configs = sorted((Path(__file__).parent.parent / "archiso/airootfs/etc/calamares/modules").glob("*.conf"))
bad = 0
for conf in configs:
    module = conf.stem.split("_")[0]
    schema = rules / module / f"{module}.schema.yaml"
    if not schema.exists():
        print(f"{conf.name}: no rules to check against")
        continue
    data = yaml.safe_load(conf.read_text()) or {}
    for e in jsonschema.Draft7Validator(yaml.safe_load(schema.read_text())).iter_errors(data):
        print(f"{conf.name}: {'/'.join(map(str, e.path)) or 'file'}: {e.message}")
        bad += 1
if not configs or bad:
    sys.exit("installer settings have mistakes" if configs else "no installer settings found")
print(f"installer settings OK ({len(configs)} files)")
