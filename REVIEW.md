# Implementation review and validation

This is the implementer's review, not an independent audit. The pinned
`eth-security` material informed the access-control, transfer-failure,
timestamp-boundary, and reentrancy checks. Its unrelated token, oracle, and
upgrade patterns were not added to this record-only contract.

## Reviewed behavior

- **Authority:** The supplied owner is fixed in bytecode. Neither `msg.sender`
  nor `tx.origin` determines deployment ownership. No function can change the
  owner, root, times, or stored records. The only privileged action is a native
  ETH sweep at or after expiry.
- **Time:** Claim checks use the exact half-open interval requested. Time checks
  precede duplicate/proof checks. Successful timestamps fit `uint64`. The
  constructor does not read the timestamp and is tested at zero, both window
  boundaries, the maximum `uint256`, and fuzzed timestamps.
- **Records:** Each claimed index occupies one bit in a mapping of 256-bit words.
  Separate records retain the caller, raw leaf, and timestamp. Setting another
  bit cannot overwrite the first record; tests cover both shared and distinct
  words, including the maximum index.
- **Proof semantics:** The API deliberately verifies a caller-supplied raw leaf
  against the constant root. It does not derive the leaf from an index or caller,
  restrict the tree depth, or prevent the empty-proof/root input. The README
  explains why records cannot establish recipient eligibility or gift ownership.
- **Custody:** Claims have no payout and require no deposit. Native ETH is
  optional and wholly sweepable by the fixed owner after expiry. There is no
  token rescue or refund ledger.
- **External calls:** Only sweeping makes an external call. The guard is entered
  before authorization and time/recipient checks. The sweep event precedes the
  call; transfer failure reverts it along with the call. A recipient can reject
  its own sweep, but cannot prevent a retry to a different recipient. Tests
  verify the guard's specific error on a callback from the authorized owner,
  avoiding a test that would pass solely because the callback was unauthorized.
- **Deployment:** The zero-argument, nonpayable constructor calls no external
  address. All library calls are internal. The runtime has no proxy or upgrade
  path, delegated execution, or destruction path. The protected runtime-size
  and reachable-opcode checks are mirrored in local tests under Solidity 0.8.24.

## Validation scope

The local suite has 37 passing tests, including 10 fuzz tests with 1024 runs
each at the task's pinned seed. Solidity 0.8.24 compilation and Foundry formatting
checks are required alongside the suite. Dependency checksums allow validation
that the vendored sources match the recorded upstream copies.

The provided deployment-floor templates use a separate launch harness and
environment-provided bytecode, factory, salts, and predicted addresses; the owner
template also imports a harness file not supplied here. They are read as inputs,
not added to this project's tests. Local factory deployment, ownership, runtime
size, and opcode tests cover the applicable behavior. The launch's own harness
remains the final authority for deployment integration.

Foundry's lint diagnostics include timestamp comparisons and the narrowing
timestamp cast. Those are intentional: the fixed timestamps define the product,
and the cast occurs only after the bounded claim-window checks. Any reentrancy
diagnostic should be assessed against the actual inlined MerkleProof code (no
external call) and the OpenZeppelin storage guard on sweeps. The guard's behavior
is exercised directly. No lint suppression substitutes for a test.

No live transaction, explorer verification, mainnet/fork test, Slither analysis,
Mythril analysis, or independent audit is claimed. No nonempty successful proof
from the organizer's original tree was available; successful claims use the
mathematically valid root/empty-proof input on the unmodified production contract.

## Release responsibilities

The launch operator must run the final deployment harness, deploy the single
application on Sepolia with the documented build and zero arguments, verify its
source and parameters, and publish its confirmed address. The organizer must
communicate that recording is public and does not establish gift eligibility.
The fixed owner must secure its account and verify any post-expiry sweep
recipient. An independent contributor should review the final source and launch
manifest before release, particularly the public claim semantics and optional
ETH custody.
