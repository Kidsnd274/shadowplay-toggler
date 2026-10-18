/// Legacy values are retained for review; migration never writes to the driver.
enum RuleIntent { explicit, restoreDefault, legacy }

RuleIntent parseRuleIntent(String? value) => RuleIntent.values.firstWhere(
  (kind) => kind.name == value,
  orElse: () => RuleIntent.legacy,
);
