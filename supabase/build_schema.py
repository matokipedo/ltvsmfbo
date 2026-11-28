# Builds supabase/schema.sql from schema.template.sql + seed/funders.json.  Run: python3 supabase/build_schema.py
import json, pathlib
d = pathlib.Path(__file__).parent
t = (d / 'schema.template.sql').read_text()
j = json.dumps(json.loads((d / 'seed' / 'funders.json').read_text()), ensure_ascii=False)
assert t.count('__FUNDERS_JSON__') == 1 and '$seed$' not in j
(d / 'schema.sql').write_text(t.replace('__FUNDERS_JSON__', j))
print('schema.sql written,', len(json.loads(j)), 'funders')
