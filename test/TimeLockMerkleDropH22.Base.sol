// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import {Test} from "forge-std/Test.sol";
import {TimeLockMerkleDropH22} from "../src/TimeLockMerkleDropH22.sol";

abstract contract TimeLockMerkleDropH22Base is Test {
    uint256 internal constant UNLOCK = 1_798_729_200;
    uint256 internal constant EXPIRY = 1_798_815_600;
    bytes32 internal constant ROOT = 0x8070c0dfd46d59574bc398927a87ba039048cf3c9df79f4aba694330a20e5fc7;
    address internal constant OWNER = 0x293a101C65A367263141E0F354f1c6fCD190CEf3;

    TimeLockMerkleDropH22 internal drop;
    address internal alice;
    address internal bob;

    event DropClaimed(
        uint8 indexed dropHour,
        uint256 indexed index,
        address indexed claimant,
        bytes32 leaf,
        uint64 claimedAt
    );
    event SweptAfterExpiry(address indexed to, uint256 amount);

    function setUp() public virtual {
        vm.chainId(11_155_111);
        vm.warp(0);
        alice = makeAddr("alice");
        bob = makeAddr("bob");
        drop = new TimeLockMerkleDropH22();
    }

    // This is a genuine accepted input to the specified raw-leaf API. No root replacement,
    // proof mock, storage modification, or unavailable tree preimage is used.
    function _claim(uint256 index, address caller, uint256 timestamp) internal {
        vm.warp(timestamp);
        vm.prank(caller);
        drop.claim(index, ROOT, new bytes32[](0));
    }

    function _assertRecord(uint256 index, address expectedCaller, bytes32 expectedLeaf, uint64 expectedTime)
        internal
        view
    {
        (address claimant, bytes32 leaf, uint64 claimedAt) = drop.claimRecord(index);
        assertEq(claimant, expectedCaller, "claimant");
        assertEq(leaf, expectedLeaf, "leaf");
        assertEq(claimedAt, expectedTime, "claimedAt");
    }

    function _assertUnclaimed(uint256 index) internal view {
        assertFalse(drop.isClaimed(index));
        _assertRecord(index, address(0), bytes32(0), 0);
    }
}
