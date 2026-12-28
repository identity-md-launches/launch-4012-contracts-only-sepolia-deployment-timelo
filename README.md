# TimeLockMerkleDropH22

The standalone Hour 22 contract for cee.wtf's Secret Santa (#simsanta),
“Hour 22 — Rolling Horizon: 24 Hourly Windows Across a 47-Hour Arc.” This project
implements only Hour 22. It records claims during one fixed 24-hour window.
It is not an ERC-20, ERC-721, reward distributor, or share vault. Claims mint
nothing, transfer nothing, and charge no protocol fee. Network gas still applies.

## Fixed deployment parameters

| Parameter | Value |
| --- | --- |
| Network | Sepolia, chain ID `11155111` |
| Deployable contract | `src/TimeLockMerkleDropH22.sol:TimeLockMerkleDropH22` |
| Constructor arguments | None; nonpayable, deployment value `0` |
| Solidity compiler | Exactly `0.8.24` |
| EVM target | `shanghai` |
| Optimizer | Enabled, `200` runs |
| Metadata hash | `none` |
| `symbol()` | `TLMD22` |
| `totalSupply()` | Always `0` |
| `DROP_HOUR` | `22` |
| `UNLOCK_AT` | `1798729200` — 2026-12-31 15:00:00 UTC, inclusive |
| `EXPIRES_AT` | `1798815600` — 2027-01-01 15:00:00 UTC, exclusive for claims |
| Duration | Exactly `86400` seconds |
| `MERKLE_ROOT` | `0x8070c0dfd46d59574bc398927a87ba039048cf3c9df79f4aba694330a20e5fc7` |
| `owner()` | `0x293a101C65A367263141E0F354f1c6fCD190CEf3` |

The owner is the address named in the brief, baked into the contract. Deployment
through a factory does not give the factory, deployer, or transaction origin any
authority. There is no ownership transfer or renunciation function. The only
owner permission is sweeping optional native ETH after expiry. There are no
setters, initializers, pause controls, upgrades, proxies, tokens, or fee settings.

The constructor has no timestamp check and makes no external call. It can be
deployed before, during, or after the claim window, even on an otherwise empty
chain. Late deployment does not extend the window. The network is an operational
deployment parameter, not an on-chain chain-ID restriction.

## Claim behavior and assumptions

`claim(uint256 index, bytes32 leaf, bytes32[] proof)` applies these checks in order:

1. Before `UNLOCK_AT`: revert `NotYetUnlocked()`.
2. At or after `EXPIRES_AT`: revert `DropExpired()`.
3. If this index is already claimed: revert `AlreadyClaimed()`.
4. If `MerkleProof.verify(proof, MERKLE_ROOT, leaf)` is false: revert `InvalidProof()`.

A successful call sets one bit in a packed bitmap (256 indices per storage
word), permanently records `msg.sender`, the supplied leaf, and
`uint64(block.timestamp)`, and emits:

```solidity
event DropClaimed(
    uint8 indexed dropHour,
    uint256 indexed index,
    address indexed claimant,
    bytes32 leaf,
    uint64 claimedAt
);
```

All `uint256` indices are supported, including zero and the maximum value.
The claim timestamp cannot truncate because every accepted timestamp is below
`EXPIRES_AT`, which fits in `uint64`. The claim method is nonpayable.

**This raw-leaf API does not enforce recipient eligibility or a committed index.**
The brief supplies neither a leaf encoding nor an index/address binding. The
contract therefore passes the supplied leaf directly to the specified
OpenZeppelin verifier. A valid leaf/proof can be reused at different indices by
different callers. A caller can also submit `leaf = MERKLE_ROOT` with an empty
proof: OpenZeppelin's single-proof verification accepts it. Thus anyone can
record any as-yet-unclaimed index during the window, and the first included
transaction wins that index. The recorded claimant is the caller, including a
relayer or smart contract, rather than a separately authenticated beneficiary.

These are explicit properties of the requested interface, covered by regression
tests. Claim records must not be used by themselves as evidence of allocation,
gift ownership, or an entitlement to funds. Adding such guarantees would require
a separately approved change to the claim specification; there is no mutable
setting that can add them to this contract.

Proof pairs use OpenZeppelin's sorted-pair Keccak-256 convention. No original tree
or nonempty valid proof for the fixed root was supplied. The success tests use
the actual deployed root and empty proof; they do not mock verification or change
the root. Fuzz tests also compare arbitrary proofs with an independent
sorted-pair calculation and exercise invalid nonempty proofs.

## Views

| View | Result |
| --- | --- |
| `isWindowOpen()` | `block.timestamp >= UNLOCK_AT && block.timestamp < EXPIRES_AT` |
| `isClaimed(index)` | Whether the bitmap contains that index |
| `claimRecord(index)` | `(address claimant, bytes32 leaf, uint64 claimedAt)`; all zero for an unclaimed index |
| `verifyLeaf(leaf, proof)` | Merkle verification only; independent of time, claimant, index, or claim state |

The four fixed drop parameters and `owner` also have public getters. There are
no token balance, approval, or transfer functions.

## Optional ETH and sweeps

An empty-calldata ETH transfer is accepted by `receive()` at any time. It does
not create shares, refunds, or claim payouts. No deposit is required for claims.
ERC-20 or NFT recovery is not implemented; do not send those assets here.

`sweepAfterExpiry(address payable to)`:

- Is callable only by the fixed owner and only when `block.timestamp >= EXPIRES_AT`.
- Uses OpenZeppelin `ReentrancyGuard`, including against callbacks from the owner.
- Rejects the zero address and the vault itself with `InvalidRecipient()`.
- Sends the entire current native ETH balance, with no protocol deduction.
- Emits `SweptAfterExpiry(address indexed to, uint256 amount)`.
- Reverts with `SweepFailed()` if the recipient rejects the transfer, preserving
  the funds and rolling back the event; the owner can retry with another recipient.
- Allows a zero-balance sweep and later sweeps of ETH received after an earlier
  sweep. The recipient is called even for a zero-balance sweep.

Unauthorized calls revert `Unauthorized()`. An authorized early call reverts
`NotYetExpired()`. Sweeping never changes claim records. The owner chooses and
must check the recipient each time. If control of the fixed owner is lost,
optional ETH cannot be recovered through a different administrator.

## Build and test

Use Foundry with Solidity `0.8.24` available to its compiler manager:

```sh
forge build
FOUNDRY_FUZZ_SEED=0xc4ba1ed8f03684a71fcc49de65d021e30eb72daf5825c562d6486671940e7241 forge test
forge fmt --check
sha256sum --check DEPENDENCIES.sha256
```

`foundry.toml` pins the same fuzz seed and 1024 runs per fuzz test. All Solidity
dependencies and their licenses are included as ordinary files under `lib/`;
there are no submodules or package installation steps. Builds need no network
once the pinned compiler is installed. No compiler binary is part of the project.
Tests use no environment-reading cheatcodes, RPC calls, FFI, or filesystem access.

The 37 tests cover inclusive/exclusive boundaries, rejection precedence,
duplicate records, bitmap isolation, maximum indices, events, metadata, optional
ETH, sweep authorization/timing, rejected recipients and retries, authorized
reentrancy, zero-balance and repeated sweeps, factory ownership, arbitrary
deployment timestamps, runtime size, and the supplied deployment floor's
reachable-opcode checks. Ten fuzz tests run 1024 cases each at the pinned seed.

See [DEPENDENCIES.md](DEPENDENCIES.md) for vendoring provenance and
[REVIEW.md](REVIEW.md) for validation scope and release responsibilities.

## Deployment handoff and after launch

Deploy exactly one application, `TimeLockMerkleDropH22`, using the compiled
creation bytecode with no arguments, no ETH, no linked libraries, and no
initialization transaction. This repository does not include a launch manifest
or broadcast script; the launch process produces the manifest and confirmed
address after acceptance. No deployment address is asserted here.

There are no owner settings to initialize after launch. The deployment operator
must confirm Sepolia, compiler settings, deployed bytecode, the root, both
timestamps, and the named owner; verify the source on the explorer and publish
the confirmed address and interface. Deployment before `UNLOCK_AT` is operationally
necessary to offer the full window, although deployment later remains possible.

The organizer is responsible for explaining the public recording semantics,
providing any off-chain tree/proof material, and defining any separate gift
delivery process. Proof membership alone authenticates no caller. Consumers
should use chain timestamps and account for transaction inclusion and reorgs,
especially near the two boundaries. The owner manages optional ETH and chooses
a sweep recipient at or after expiry. Independent review precedes release;
passing these tests is not a security audit.
