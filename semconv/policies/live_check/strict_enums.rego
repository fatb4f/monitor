package live_check_advice

import rego.v1

import data.live_check_advice.builtin

# Fail-closed strict enum enforcement for Weaver V2 live-check.
#
# Weaver's built-in enum advisor emits `undefined_enum_variant` at level
# `information`, which does not fail the default `--fail-on violation` gate.
# This policy elevates any undocumented value on a registry enum attribute
# to `violation` so emitting an invalid enum variant (e.g.
# `monitor.fsm.state: "BOGUS_STATE"`) fails `weaver registry live-check --v2`.
deny contains builtin.make_advice(advice_type, advice_level, advice_context, message) if {
	input.sample.attribute
	input.registry_attribute != null
	is_object(input.registry_attribute.type)
	members := input.registry_attribute.type.members
	count(members) > 0

	allowed := {member.value | some member in members}
	actual := object.get(input.sample.attribute, "value", null)
	not allowed[actual]

	advice_type := "undefined_enum_variant"
	advice_level := "violation"
	advice_context := {
		"attribute_key": input.sample.attribute.name,
		"attribute_value": actual,
	}
	message := sprintf(
		"Enum attribute '%s' has undocumented value '%v' (strict enum policy violation).",
		[input.sample.attribute.name, actual],
	)
}
