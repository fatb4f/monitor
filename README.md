# Monitor

Dedicated CUE-validated signal, engineering monitoring, and gated POC-candidate intelligence repository extracted from [`fatb4f/factory@9235fd4`](https://github.com/fatb4f/factory/commit/9235fd465c59f1ee68537afb6a924e558e267887).

## Architecture

1. **Contract-Driven Ingestion (`monitoring/nlp/sources.cue`, `profile.cue` → `ingest.py`)**
   - Mechanically binds all 15 monitoring catalog leaves into `wave-1` (6 high-signal leaves: `industrial-signals`, `industrial-constraints`, `engineering-signals`, `canada-clean-energy`, `canada-climate-readiness`, `financial-signals`), `wave-2` (`montreal-maker-resources`, `oss-landscapes`), and `deferred`.
   - Normalizes raw items across fixture bundles, retained `world/*/runs/` manifests, RSS/Atom feeds, and proactive grant CSVs with provenance metadata, SHA-256 digests, and explicit `#CoverageGapReport`s.
2. **Custom NLP Extraction & Triage (`dedup.py` → `classify.py` → `extract.py`)**
   - Deduplicates and clusters syndicated news into canonical real-world events while preserving primary-record precedence over `discovery-only` wires.
   - Routes clusters to monitoring leaves and priority themes (`ai`, `climate-readiness`, `clean-energy`, `electronics-repurposing`, `r-and-d`, `grid-power`, `advanced-packaging`, `critical-minerals`).
   - Extracts `entities`, `funding_or_capital_signal` (`priorityWeightOnly: true`), `engineering_mechanism`, `reality_constraints`, `choke_points`, and verbatim character-offset `evidence_spans`.
3. **Fail-Closed CUE Validation & Results Publication (`validate.py`, `monitoring/results/`)**
   - Validates every batch and extraction bundle against `contracts/architecture/nlp-monitoring.cue` and verifies verbatim quote offsets.
   - Publishes deterministic, SHA-256-indexed JSON/Markdown runs under `monitoring/results/<leaf>/` and `monitoring/results/nlp-pipeline/`.
4. **Gated Handoff (`handoff.py` → `projects/engineering-pocs/candidates/`)**
   - Validates handoff bundles against `contracts/projects/engineering-pocs/handoff.cue`.
   - Pipeline outputs enter strictly as `poc-candidate` (`proposed`), annotated with material coverage gaps; `prototype-ready` promotion stays gated on `#PrototypeReadyPromotionGate`.

## Quickstart

Requires pinned bleeding-edge CUE `v0.19.0` (`bash scripts/install_cue_master.sh`, pinned in `scripts/cue_pin.env`; `cue.mod/module.cue` deliberately sets `v0.19.0` as a canary ratchet), Python `3.12+`, and `uv`.

```bash
# Run full CUE, packaging, catalog, NLP, and monitoring validation
bash scripts/validate.sh

# Run the end-to-end Quebec/Canada vertical slice (stdout preview)
python3 -m monitoring.nlp.pipeline --fixture monitoring/nlp/fixtures/vertical_slice_quebec_grid_power.json

# Run the NLP pipeline directly on retained world manifests
python3 -m monitoring.nlp.pipeline --world-run 20261127T153805Z

# Regenerate and check the monitoring catalog
python3 scripts/project_monitoring_catalog.py
python3 scripts/project_monitoring_catalog.py --check
```
