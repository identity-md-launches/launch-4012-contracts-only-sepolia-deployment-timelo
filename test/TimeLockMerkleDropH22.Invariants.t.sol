// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import {Test} from "forge-std/Test.sol";
import {TimeLockMerkleDropH22} from "../src/TimeLockMerkleDropH22.sol";
import {MerkleFixture} from "./TimeLockMerkleDropH22.MerkleFixture.sol";

contract RefusingRecipient {}

contract SelfDestructingFunder {
    constructor(address payable target) payable {
        selfdestruct(target);
    }
}

/// @notice Drives a vault through random sequences beside a small model of what the brief requires.
/// @dev A reverting handler call is discarded by the invariant runner, assertion or not, so a mismatch
///      is written to `mismatch` and an invariant fails on it.
contract VaultHandler is Test {
    struct Expected {
        address claimant;
        bytes32 leaf;
        uint256 claimedAt;
    }

    uint256 private constant UNLOCK = 1_798_729_200;
    uint256 private constant EXPIRY = 1_798_815_600;
    address private constant OWNER = 0x293a101C65A367263141E0F354f1c6fCD190CEf3;

    TimeLockMerkleDropH22 public immutable vault;
    address public immutable refusing = address(new RefusingRecipient());
    bytes32[] private _validLeaves;
    bytes32[][] private _validProofs;

    address[4] public actors = [OWNER, address(0xA11CE), address(0xB0B), address(0xCA401)];
    address[2] public sinks = [address(0x51111), address(0x52222)];
    uint256[10] public indices =
        [uint256(0), 1, 7, 255, 256, 257, 511, 512, type(uint256).max - 1, type(uint256).max];

    uint256 public clock = UNLOCK - 12 hours;
    uint256 public funded;
    uint256 public swept;
    uint256 public claims;
    uint256 public refusedClaims;
    uint256 public refusedSweeps;
    string public mismatch;
    mapping(uint256 index => Expected) private _expected;

    constructor(TimeLockMerkleDropH22 vault_, bytes32[] memory leaves, bytes32[][] memory proofs) {
        vault = vault_;
        _validLeaves = leaves;
        for (uint256 i; i < proofs.length; ++i) {
            _validProofs.push(proofs[i]);
        }
    }

    modifier atClock() {
        vm.warp(clock);
        _;
    }

    function expected(uint256 index) external view returns (Expected memory) {
        return _expected[index];
    }

    function indexCount() external pure returns (uint256) {
        return 10;
    }

    /// @dev Time never runs backwards. A quarter of the steps land on a boundary still ahead.
    function advance(uint256 seed) external {
        uint256 choice = seed % 16;
        uint256[4] memory edges = [UNLOCK - 1, UNLOCK, EXPIRY - 1, EXPIRY];
        if (choice < 4 && edges[choice] > clock) clock = edges[choice];
        else clock += (seed >> 8) % 6 hours;
        vm.warp(clock);
    }

    function claim(uint256 actorSeed, uint256 indexSeed, uint256 proofSeed, uint256 spoil) external atClock {
        address actor = actors[actorSeed % actors.length];
        uint256 index = indices[indexSeed % indices.length];
        uint256 which = proofSeed % _validLeaves.length;
        bytes32 leaf = _validLeaves[which];
        bytes32[] memory proof = _validProofs[which];
        bool bad = spoil % 4 == 0;
        if (bad) leaf ^= bytes32(uint256(1) << ((spoil >> 8) & 255));

        bytes4 want;
        if (clock < UNLOCK) want = TimeLockMerkleDropH22.NotYetUnlocked.selector;
        else if (clock >= EXPIRY) want = TimeLockMerkleDropH22.DropExpired.selector;
        else if (_expected[index].claimedAt != 0) want = TimeLockMerkleDropH22.AlreadyClaimed.selector;
        else if (bad) want = TimeLockMerkleDropH22.InvalidProof.selector;

        vm.prank(actor);
        (bool ok, bytes memory result) =
            address(vault).call(abi.encodeCall(vault.claim, (index, leaf, proof)));
        _check(ok, result, want, "claim: wrong outcome");
        if (ok) {
            // The first success is what the record must say for ever; a second one is a mismatch.
            if (_expected[index].claimedAt == 0) _expected[index] = Expected(actor, leaf, clock);
            ++claims;
        } else {
            ++refusedClaims;
        }
    }

    function deposit(uint256 actorSeed, uint96 amount) external atClock {
        address actor = actors[actorSeed % actors.length];
        vm.deal(actor, amount);
        vm.prank(actor);
        (bool ok,) = address(vault).call{value: amount}("");
        if (!ok) mismatch = "deposit refused";
        else funded += amount;
    }

    function force(uint96 amount) external atClock {
        vm.deal(address(this), amount);
        new SelfDestructingFunder{value: amount}(payable(address(vault)));
        funded += amount;
    }

    function sweep(uint256 actorSeed, uint256 toSeed) external atClock {
        // Half the attempts come from the owner; the rest rotate through every actor.
        address actor = actorSeed % 2 == 0 ? OWNER : actors[(actorSeed >> 1) % actors.length];
        address[5] memory targets = [sinks[0], sinks[1], refusing, address(0), address(vault)];
        address to = targets[toSeed % targets.length];

        bytes4 want;
        if (actor != OWNER) {
            want = TimeLockMerkleDropH22.Unauthorized.selector;
        } else if (clock < EXPIRY) {
            want = TimeLockMerkleDropH22.NotYetExpired.selector;
        } else if (to == address(0) || to == address(vault)) {
            want = TimeLockMerkleDropH22.InvalidRecipient.selector;
        } else if (to == refusing) {
            want = TimeLockMerkleDropH22.SweepFailed.selector;
        }

        uint256 held = funded - swept;
        vm.prank(actor);
        (bool ok, bytes memory result) =
            address(vault).call(abi.encodeCall(vault.sweepAfterExpiry, (payable(to))));
        _check(ok, result, want, "sweep: wrong outcome");
        if (ok) swept += held;
        else ++refusedSweeps;
    }

    function _check(bool ok, bytes memory result, bytes4 want, string memory what) private {
        bytes4 got = result.length >= 4 ? bytes4(result) : bytes4(0);
        if (ok != (want == bytes4(0)) || got != want) mismatch = what;
    }
}

/// @dev The same invariants run on the production vault and on one with a tree of eight leaves.
abstract contract VaultInvariants is MerkleFixture {
    VaultHandler internal handler;

    function _vault() internal virtual returns (TimeLockMerkleDropH22, bytes32[] memory, bytes32[][] memory);

    function setUp() public override {
        super.setUp();
        (TimeLockMerkleDropH22 vault, bytes32[] memory leaves, bytes32[][] memory proofs) = _vault();
        drop = vault;
        handler = new VaultHandler(vault, leaves, proofs);
        bytes4[] memory selectors = new bytes4[](6);
        selectors[0] = VaultHandler.advance.selector;
        selectors[1] = VaultHandler.claim.selector;
        selectors[2] = VaultHandler.deposit.selector;
        selectors[3] = VaultHandler.force.selector;
        selectors[4] = VaultHandler.sweep.selector;
        selectors[5] = VaultHandler.claim.selector; // claims are the common call
        targetContract(address(handler));
        targetSelector(FuzzSelector({addr: address(handler), selectors: selectors}));
    }

    /// @notice Every call did what the brief says for that time, caller, index and proof.
    function invariant_everyCallHasItsSpecifiedOutcome() public view {
        assertEq(handler.mismatch(), "");
    }

    /// @notice All ETH ever sent in is in the vault or was swept by the owner; before expiry, none was.
    function invariant_etherIsConserved() public view {
        uint256 paidOut = handler.sinks(0).balance + handler.sinks(1).balance;
        assertEq(address(drop).balance + paidOut, handler.funded(), "ETH appeared or vanished");
        assertEq(paidOut, handler.swept(), "ETH left other than by a sweep");
        assertEq(handler.refusing().balance, 0);
        if (handler.clock() < EXPIRY) assertEq(paidOut, 0, "ETH left before expiry");
    }

    /// @notice Bitmap and record agree, and hold the first successful claim for ever.
    function invariant_recordsAreTheFirstClaimsAndNeverChange() public view {
        uint256 marked;
        for (uint256 i; i < handler.indexCount(); ++i) {
            uint256 index = handler.indices(i);
            VaultHandler.Expected memory want = handler.expected(index);
            (address claimant, bytes32 leaf, uint64 claimedAt) = drop.claimRecord(index);
            assertEq(drop.isClaimed(index), want.claimedAt != 0, "bitmap");
            assertEq(claimant, want.claimant, "claimant");
            assertEq(leaf, want.leaf, "leaf");
            assertEq(claimedAt, want.claimedAt, "claimedAt");
            if (drop.isClaimed(index)) {
                ++marked;
                assertTrue(claimedAt >= UNLOCK && claimedAt < EXPIRY, "claimed outside the window");
            }
        }
        assertEq(marked, handler.claims(), "one successful claim per marked index");
        // Neighbours in the same and other words that nobody claims.
        _assertUnclaimed(2);
        _assertUnclaimed(254);
        _assertUnclaimed(513);
        _assertUnclaimed(type(uint256).max - 256);
    }

    /// @notice The window follows the clock, and the metadata never moves.
    function invariant_windowAndMetadata() public {
        vm.warp(handler.clock());
        assertEq(drop.isWindowOpen(), handler.clock() >= UNLOCK && handler.clock() < EXPIRY);
        assertEq(drop.totalSupply(), 0);
        assertEq(drop.symbol(), "TLMD22");
        assertEq(drop.owner(), OWNER);
    }

    /// @notice The handler reaches every outcome, so the invariants above are not vacuous.
    function test_handlerReachesEveryPhase() public {
        handler.deposit(1, 5 ether);
        handler.force(1 ether);
        handler.claim(1, 0, 0, 1); // too early
        handler.sweep(0, 0); // too early
        assertEq(handler.refusedClaims(), 1);
        assertEq(handler.refusedSweeps(), 1);

        handler.advance(1);
        assertEq(handler.clock(), UNLOCK);
        handler.claim(1, 0, 0, 0); // spoiled proof
        handler.claim(1, 0, 0, 1);
        handler.claim(2, 0, 0, 1); // duplicate
        handler.claim(2, 9, 0, 1);
        assertEq(handler.claims(), 2);
        assertEq(handler.refusedClaims(), 3);

        handler.advance(3);
        assertEq(handler.clock(), EXPIRY);
        handler.claim(1, 1, 0, 1); // too late
        handler.sweep(3, 0); // stranger
        handler.sweep(0, 2); // refusing recipient
        handler.sweep(0, 3); // zero address
        handler.sweep(0, 4); // the vault itself
        assertEq(handler.refusedClaims(), 4);
        assertEq(handler.refusedSweeps(), 5);
        assertEq(handler.swept(), 0);
        handler.sweep(0, 0);
        assertEq(handler.swept(), 6 ether);

        invariant_everyCallHasItsSpecifiedOutcome();
        invariant_etherIsConserved();
        invariant_recordsAreTheFirstClaimsAndNeverChange();
        invariant_windowAndMetadata();
    }
}

/// forge-config: default.invariant.runs = 256
/// forge-config: default.invariant.depth = 100
contract TimeLockMerkleDropH22InvariantsTest is VaultInvariants {
    function _vault()
        internal
        view
        override
        returns (TimeLockMerkleDropH22, bytes32[] memory leaves, bytes32[][] memory proofs)
    {
        leaves = new bytes32[](1);
        leaves[0] = ROOT;
        proofs = new bytes32[][](1);
        return (drop, leaves, proofs);
    }
}

/// forge-config: default.invariant.runs = 256
/// forge-config: default.invariant.depth = 100
contract TimeLockMerkleDropH22TreeInvariantsTest is VaultInvariants {
    function _vault()
        internal
        override
        returns (TimeLockMerkleDropH22, bytes32[] memory leaves, bytes32[][] memory proofs)
    {
        leaves = _leaves(22, 8);
        proofs = new bytes32[][](8);
        bytes32 root;
        for (uint256 i; i < 8; ++i) {
            (root, proofs[i]) = _tree(leaves, i);
        }
        return (_vaultWithRoot(root), leaves, proofs);
    }
}
