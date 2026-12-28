// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import {TimeLockMerkleDropH22} from "../src/TimeLockMerkleDropH22.sol";
import {TimeLockMerkleDropH22Base} from "./TimeLockMerkleDropH22.Base.sol";

contract LocalDeploymentFactory {
    function deploy(bytes32 salt) external returns (TimeLockMerkleDropH22) {
        return new TimeLockMerkleDropH22{salt: salt}();
    }
}

contract TimeLockMerkleDropH22DeploymentTest is TimeLockMerkleDropH22Base {
    function test_factoryDeploymentNeverAssignsFactoryOrOriginAsOwner() public {
        LocalDeploymentFactory factory = new LocalDeploymentFactory();
        vm.prank(alice, bob);
        TimeLockMerkleDropH22 deployed = factory.deploy(keccak256("hour 22"));
        assertEq(deployed.owner(), OWNER);
        assertNotEq(deployed.owner(), address(factory));
        assertNotEq(deployed.owner(), alice);
        assertNotEq(deployed.owner(), bob);
        assertEq(deployed.MERKLE_ROOT(), ROOT);
        vm.warp(EXPIRY);
        vm.prank(address(factory));
        vm.expectRevert(TimeLockMerkleDropH22.Unauthorized.selector);
        deployed.sweepAfterExpiry(payable(alice));
    }

    function test_deploymentAtAllTimeBoundaries() public {
        uint256[6] memory timestamps = [uint256(0), UNLOCK - 1, UNLOCK, EXPIRY - 1, EXPIRY, type(uint256).max];
        LocalDeploymentFactory factory = new LocalDeploymentFactory();
        for (uint256 i; i < timestamps.length; ++i) {
            vm.warp(timestamps[i]);
            TimeLockMerkleDropH22 deployed = factory.deploy(bytes32(i));
            assertGt(address(deployed).code.length, 0);
            assertEq(deployed.owner(), OWNER);
            assertEq(deployed.UNLOCK_AT(), UNLOCK);
            assertEq(deployed.EXPIRES_AT(), EXPIRY);
        }
    }

    function test_runtimeSizeAndReachableOpcodesMeetDeploymentFloor() public view {
        bytes memory code = address(drop).code;
        assertGt(code.length, 0);
        assertLe(code.length, 24_576);
        assertLe(type(TimeLockMerkleDropH22).creationCode.length, 49_152);
        bool reachable = true;
        for (uint256 j; j < code.length; ++j) {
            uint8 op = uint8(code[j]);
            if (op == 0x5b) reachable = true;
            if (op >= 0x60 && op <= 0x7f) {
                j += op - 0x5f;
                continue;
            }
            if (reachable) assertTrue(op != 0xf4 && op != 0xf2 && op != 0xff, "forbidden opcode");
            if (op == 0x00 || op == 0x56 || op == 0xf3 || op == 0xfd || op == 0xfe || op == 0xff) {
                reachable = false;
            }
        }
    }

    function testFuzz_constructorDoesNotRevertOnTimestamp(uint256 timestamp) public {
        vm.warp(timestamp);
        vm.prank(alice, bob);
        TimeLockMerkleDropH22 deployed = new TimeLockMerkleDropH22();
        assertEq(deployed.owner(), OWNER);
        assertEq(deployed.MERKLE_ROOT(), ROOT);
        assertEq(deployed.isWindowOpen(), timestamp >= UNLOCK && timestamp < EXPIRY);
    }
}
