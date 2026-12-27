# Monitor repository instructions

Standalone signal, world-event, and engineering monitoring repository extracted
from `fatb4f/factory@9235fd4`.

## Normative authority model

Normative semantics remain at the narrowest CUE authority:

- Catalog & navigation: `contracts/architecture/monitoring-catalog.cue`, `monitoring.cue`, `registry.cue`
- Custom NLP monitoring pipeline: `contracts/architecture/nlp-monitoring.cue`, `monitoring/nlp/sources.cue`, `monitoring/nlp/profile.cue`
- Gated POC handoff & promotion: `contracts/projects/engineering-pocs/contract.cue`, `contracts/projects/engineering-pocs/handoff.cue`, `projects/engineering-pocs/.agents/AGENTS.md`
- World domain authorities: `contracts/world/<domain>/`
- Montréal maker resources (Wave 2): `monitoring/montreal-maker-resources/`
- Normalized result publication: `monitoring/results/contract.cue`, `monitoring/results/AGENTS.md`

Generated projections (`monitoring/README.md`, `monitoring/catalog.json`,
`monitoring/nlp/pyproject.toml`, `monitoring/montreal-maker-resources/pyproject.toml`)
must never be hand-edited.

## Semantic guardrails

- Funding and capital signals are `priorityWeightOnly: true` and never substitute for an admitted engineering mechanism and explicit industrial problem evidence.
- NLP pipeline outputs enter `projects/engineering-pocs/candidates/` strictly as `poc-candidate` hypotheses in state `proposed`, annotated with material coverage gaps.
- Promotion to `prototype-ready` remains gated on `#PrototypeReadyPromotionGate` (proposition, bounded test, expected learning, falsifiers, reviewer admission, and zero rationale-invalidating coverage gaps).

## Validation

Run the full standalone qualification gate from the repository root:

```bash
bash scripts/validate.sh
```
