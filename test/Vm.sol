// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

/// @notice Minimal Foundry cheatcode interface (subset actually used).
///         Avoids a forge-std dependency so tests build with zero downloads
///         beyond solc itself.
interface Vm {
    function prank(address msgSender) external;
    function startPrank(address msgSender) external;
    function stopPrank() external;
    function deal(address account, uint256 newBalance) external;
    function expectRevert() external;
    function expectRevert(bytes calldata revertData) external;
    function createSelectFork(string calldata urlOrAlias) external returns (uint256 forkId);
    function envOr(string calldata name, string calldata defaultValue) external returns (string memory value);
    function addr(uint256 privateKey) external returns (address);
}

/// @notice Tiny assertion helpers (revert with a message on failure).
abstract contract TestLite {
    Vm internal constant vm = Vm(0x7109709ECfa91a80626fF3989D68f67F5b1DD12D);

    function assertEq(uint256 a, uint256 b, string memory what) internal pure {
        require(a == b, what);
    }

    function assertEq(address a, address b, string memory what) internal pure {
        require(a == b, what);
    }

    function assertTrue(bool cond, string memory what) internal pure {
        require(cond, what);
    }

    function assertFalse(bool cond, string memory what) internal pure {
        require(!cond, what);
    }
}
