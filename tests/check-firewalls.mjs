// An assertion on the IAP rule alone would miss a second, broader allow rule.
import { createInterface } from "node:readline";
import assert from "node:assert/strict";

let rules;
let passed = false;
const diagnostics = [];
for await (const line of createInterface({ input: process.stdin })) {
  const event = JSON.parse(line);
  // Terraform also emits diagnostics for expected failures in the negative tests.
  if (event.type === "diagnostic") diagnostics.push([event["@message"], event.diagnostic.detail]);
  if (event.type === "test_summary") {
    passed = event.test_summary.status === "pass";
    console.log(event["@message"]);
  }
  if (event.type !== "test_plan" || event["@testrun"] !== "private_network") continue;

  rules = event.test_plan.resource_changes
    .filter(resource => resource.type === "google_compute_firewall" && resource.mode === "managed")
    .map(resource => resource.address);
}
if (!passed) for (const diagnostic of diagnostics) console.error(...diagnostic);
assert(passed, "Terraform tests did not complete successfully.");
assert(rules, "Missing private_network plan. Run terraform test -verbose -json.");
assert.deepEqual(rules, ["google_compute_firewall.allow_iap_ssh"],
  "Review any new VPC firewall rule before expanding the expected list");
