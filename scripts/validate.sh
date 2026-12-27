#!/usr/bin/env bash
set -euo pipefail

cd "$(git rev-parse --show-toplevel)"

section() {
  printf '\n== %s ==\n' "$1"
}

section "CUE contracts"
cue vet -c=false ./registry.cue
cue vet -c=false ./contracts/architecture ./oss-landscapes/contracts
cue vet -c=false ./contracts/projects/engineering-pocs:engineeringpocs
cue vet -c=false ./contracts/world/engineering-signals:engineeringsignals
cue vet -c=false ./contracts/world/industrial-signals:industrialsignals
cue vet -c=false ./contracts/world/industrial-constraints:industrialconstraints
cue vet -c=false ./contracts/world/canada-clean-energy:cleanenergy
cue vet -c=false ./contracts/world/canada-climate-readiness:climatereadiness
cue vet -c=false ./contracts/world/financial-signals:financialsignals
cue vet -c=false ./contracts/world/resource-allocation:resourceallocation
cue vet -c=false ./contracts/world/financial-opportunities:financialopportunities
cue vet -c=false ./contracts/state:state
cue vet -c=false ./contracts/workers/upstream-monitor:upstreammonitor
cue vet -c=false ./contracts/workers/upstream-monitor/profiles_oss_landscapes
cue vet -c ./python-stack:pythonstack
cue vet -c=false ./monitoring ./monitoring/results
cue vet -c ./monitoring/montreal-maker-resources
cue vet -c ./monitoring/nlp
cue export . -e monitoringCatalog --out json >/dev/null
cue export ./monitoring -e worktreeProfile >/dev/null

section "Catalog, packaging & Review Desk"
python3 scripts/project_monitoring_catalog.py --check
python3 monitoring/tests/check_catalog.py
python3 python-stack/project_to_toml.py check monitoring/nlp
python3 python-stack/project_to_toml.py check monitoring/montreal-maker-resources
python3 monitoring/tests/check_montreal_maker_resources.py
python3 monitoring/tests/check_landscapes.py
python3 -m monitoring.tests.check_results_desk --collections-only

section "Monitoring & NLP unit tests"
python3 -m unittest -v \
  monitoring.tests.test_nlp_pipeline \
  monitoring.tests.test_results \
  monitoring.tests.test_industrial_signals \
  monitoring.tests.test_constraints_results

section "Industrial signals historical audit"
python3 -m monitoring.results.industrial_audit >/dev/null

printf '\nAll monitor validation suites passed.\n'
