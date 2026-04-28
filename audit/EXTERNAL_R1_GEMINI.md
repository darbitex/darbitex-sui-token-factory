# External R1 Audit Response — Gemini

**Auditor:** Gemini
**Date:** 2026-04-29
**Bundle reviewed:** `AUDIT_R1_BUNDLE.md` (1554 LOC, includes F-1/F-2/F-3/F-4/F-9/F-10/F-11 patches)

---

## Executive summary

**GREEN.** The `darbitex_sui_token_factory::factory` module is an exceptionally tight, secure, and logically sound implementation of a permissionless token launchpad. By consuming the `TreasuryCap`, `MetadataCap`, and caller's `UpgradeCap` by value within a single atomic transaction, the factory successfully guarantees total immutability and a fixed 1B supply without relying on internal administrative oversight. No fund-loss vectors, supply inflation paths, or state corruption vulnerabilities were identified.

---

## Findings

### INFO-1 Package Upgrade Capability Preclusion

**Where:** `sources/factory.move`:174-176
**Severity:** INFO
**Issue:** The validation logic checking the caller's `UpgradeCap` against the `T` defining package is brilliantly designed, but it enforces an auditable-but-undocumented flow restriction. If a user publishes their OTW package and then pushes an upgrade *before* calling `launch<T>`, `package::upgrade_package(&user_upgrade_cap)` will return the v2 package ID. However, `object::id_from_address(type_name::defining_id<T>())` evaluates to the original v1 package ID. The resulting mismatch will cause `E_UPGRADE_CAP_MISMATCH` to abort the launch.
**Impact:** Launching tokens on already-upgraded packages will fail. This does not result in fund loss (atomic rollback), and it actually serves as a highly desirable fail-safe enforcing that tokens are launched on a fresh, untampered v1 package.
**Recommendation:** No contract-layer fix is required. This is a secure boundary, but frontend wizards and external documentation must clearly state that `launch` must occur on the original v1 package before any upgrades take place.

---

## Math invariants reviewed

* **`coin::total_supply(&treasury) == 0` pre-mint guard:** Verified. Successfully guarantees that the subsequent 1B mint is the *only* mint ever executed for `T`.
* **Exact fee routing (`coin::value(&fee) == tier_fee`):** Verified. Strict equality prevents partial payments, and since the lowest tier is bounded at 10,000,000, a zero-fee launch is impossible.
* **Symbol string boundary validation:** Verified. The byte loop accurately restricts `sym_bytes` to `0x21` through `0x7E`, successfully rejecting `0x20` (spaces) and multi-byte characters while maintaining case sensitivity.
* **Icon URL prefix matching (`[0..11] == b"data:image/"`):** Verified. Byte-wise checking cleanly enforces the RFC-2397 schema requirement to prevent off-chain rot.

---

## Attack surface checked

* **Fund-loss via partial launch execution:** No exploit found. The Sui VM's native transaction atomicity ensures that if any string validation, capability consumption, or duplication assertion (`E_SYMBOL_TAKEN`) fails, the consumed `Coin<D>` fee is atomically rolled back to the caller.
* **Supply inflation post-launch:** No exploit found. The `sui::coin_registry::make_supply_burn_only` function demands the `TreasuryCap<T>` by value. It cannot be duplicated, meaning minting authority is permanently extinguished.
* **Mismatched `UpgradeCap` spoofing:** No exploit found. The comparison between the capability's authorized package and the defining ID of the generic `T` successfully patches the Tier-3 footgun. It cryptographically tethers the caller's OTW package to the transaction.
* **Re-entrancy via malicious `T` callbacks:** No exploit found. `T` exists entirely as a phantom type within standard framework capabilities; it is never instantiated or dropped inside the module, so no custom destructors can hijack the transaction flow.
* **Fee extraction or skimming:** No exploit found. The `fee` object is passed transparently to the verified mainnet address `0x898d83f0e128eb2024e435bc9da116d78f47c631e74096e505f5c86f8910b0d7` via `donate_to_sp`. The factory's balance sheet is non-existent.

---

## Final recommendation

**Ship-ready.** The v0.1.0 module meets and exceeds the security parameters for a permissionless mainnet factory. The dependency resolution chain correctly points to the immutable `D` module, and the 4-dimension atomic seal at Tx3 effectively guarantees the advertised invariants for every deployed token. Proceed with deployment.
