// SPDX-License-Identifier: AGPL-3.0-or-later
pragma solidity ^0.8.34;

import { ERC1967Proxy } from "../lib/oz/contracts/proxy/ERC1967/ERC1967Proxy.sol";

import { Ethereum } from "../lib/spark-address-registry/src/Ethereum.sol";

import { TokenFuzzChecks } from "../lib/token-tests/src/TokenFuzzChecks.sol";

import { IFTMS } from "../src/IFTMS.sol";

import { FTMS } from "../src/FTMS.sol";

contract ERC20Tests is TokenFuzzChecks {

    bytes32 internal OPERATOR_ROLE = keccak256("OPERATOR_ROLE");
    bytes32 internal WARDEN_ROLE   = keccak256("WARDEN_ROLE");

    address internal admin    = makeAddr("admin");
    address internal alice    = makeAddr("alice");
    address internal bob      = makeAddr("bob");
    address internal operator = makeAddr("operator");
    address internal spender  = makeAddr("spender");
    address internal warden   = makeAddr("warden");

    // The FTMS vault, named `spPrime` as in `spPRIME`'s tests to keep the diff against them small.
    FTMS internal spPrime;

    function setUp() public {
        vm.createSelectFork(getChain("mainnet").rpcUrl, _getBlock());

        spPrime = FTMS(
            address(new ERC1967Proxy(
                address(new FTMS()),
                abi.encodeCall(
                    IFTMS.initialize,
                    (Ethereum.SPARK_VAULT_V2_SPUSDC, Ethereum.SPARK_VAULT_V2_SPUSDC, "FTMS USDC", "ftmsUSDC", admin, 1, 1, 1)
                )
            ))
        );

        vm.startPrank(admin);
        spPrime.grantRole(OPERATOR_ROLE, operator);
        spPrime.grantRole(WARDEN_ROLE,   warden);
        spPrime.setVSRBounds(1e27, spPrime.MAX_VSR());
        vm.stopPrank();
    }

    function _getBlock() internal pure returns (uint256) {
        return 26148600;
    }

    function test_erc20() external {
        checkBulkERC20(address(spPrime), "FTMS", "FTMS USDC", "ftmsUSDC", "1", 6);
    }

    function testFuzz_erc20(uint256 amount1, uint256 amount2, uint256 vsr, uint256 warpTime) external {
        amount1  = bound(amount1,  0,    1e36);
        amount2  = bound(amount2,  0,    1e36);
        vsr      = bound(vsr,      1e27, 1.000000012857214317438491659e27);  // 0 to 50% APY
        warpTime = bound(warpTime, 0,    10 days);

        vm.prank(operator);
        spPrime.setVSR(vsr);

        skip(warpTime);

        checkBulkERC20Fuzz({
            _token        : address(spPrime),
            _contractName : "FTMS",
            from          : makeAddr("from"),
            to            : makeAddr("to"),
            amount1       : amount1,
            amount2       : amount2
        });
    }

    function test_permit() external {
        uint256 privateKey1 = 0x112233445566;
        uint256 privateKey2 = 0xAABBCCDDEEFF;

        checkBulkPermit(address(spPrime), "FTMS", privateKey1, privateKey2);
    }

    function testFuzz_permit(
        uint256 amount,
        uint256 deadline,
        uint256 nonce,
        uint128 privateKey
    )
        external
    {
        amount     = bound(amount,   0,                      1e36);
        deadline   = bound(deadline, vm.getBlockTimestamp(), vm.getBlockTimestamp() + 100 days);
        nonce      = bound(nonce,    0,                      type(uint256).max);

        checkBulkPermitFuzz({
            _token        : address(spPrime),
            _contractName : "FTMS",
            privKey       : privateKey,
            to            : makeAddr("to"),
            amount        : amount,
            deadline      : deadline,
            nonce         : nonce
        });
    }

    function _mintShares(address account, uint256 amount) internal {
        deal(address(spPrime), account, amount);
    }

    function _approve(address account, address spender, uint256 amount) internal {
        vm.prank(account);
        spPrime.approve(spender, amount);
    }

    function _setAccountStatus(address account, IFTMS.AccountStatus status) internal {
        vm.prank(warden);
        spPrime.setAccountStatus(account, status);
    }

    function test_transfer_fromFrozen() external {
        _setAccountStatus(alice, IFTMS.AccountStatus.FROZEN);

        vm.expectRevert(IFTMS.AccountFrozen.selector);
        vm.prank(alice);
        spPrime.transfer(bob, 100e6);
    }

    function test_transfer_toFrozen() external {
        _setAccountStatus(bob, IFTMS.AccountStatus.FROZEN);

        vm.expectRevert(IFTMS.AccountFrozen.selector);
        vm.prank(alice);
        spPrime.transfer(bob, 100e6);
    }

    function test_transfer_registeredAndNone() external {
        _mintShares(alice, 1_000e6);
        _setAccountStatus(alice, IFTMS.AccountStatus.REGISTERED);

        assertEq(spPrime.balanceOf(alice), 1_000e6);
        assertEq(spPrime.balanceOf(bob),   0);

        vm.prank(alice);
        assertTrue(spPrime.transfer(bob, 400e6));

        assertEq(spPrime.balanceOf(alice), 600e6);
        assertEq(spPrime.balanceOf(bob),   400e6);

        vm.prank(bob);
        assertTrue(spPrime.transfer(alice, 100e6));

        assertEq(spPrime.balanceOf(alice), 700e6);
        assertEq(spPrime.balanceOf(bob),   300e6);
    }

    function test_transferFrom_callerFrozen() external {
        _setAccountStatus(spender, IFTMS.AccountStatus.FROZEN);

        vm.expectRevert(IFTMS.AccountFrozen.selector);
        vm.prank(spender);
        spPrime.transferFrom(alice, bob, 100e6);
    }

    function test_transferFrom_fromFrozen() external {
        _setAccountStatus(alice, IFTMS.AccountStatus.FROZEN);

        vm.expectRevert(IFTMS.AccountFrozen.selector);
        vm.prank(spender);
        spPrime.transferFrom(alice, bob, 100e6);
    }

    function test_transferFrom_toFrozen() external {
        _setAccountStatus(bob, IFTMS.AccountStatus.FROZEN);

        vm.expectRevert(IFTMS.AccountFrozen.selector);
        vm.prank(spender);
        spPrime.transferFrom(alice, bob, 100e6);
    }

    function test_transferFrom_registeredAndNone() external {
        _mintShares(alice, 1_000e6);

        _approve(alice, spender, 1_000e6);
        _approve(bob,   spender, 1_000e6);

        _setAccountStatus(spender, IFTMS.AccountStatus.REGISTERED);

        assertEq(spPrime.balanceOf(alice), 1_000e6);
        assertEq(spPrime.balanceOf(bob),   0);

        vm.prank(spender);
        assertTrue(spPrime.transferFrom(alice, bob, 400e6));

        assertEq(spPrime.balanceOf(alice), 600e6);
        assertEq(spPrime.balanceOf(bob),   400e6);

        _setAccountStatus(spender, IFTMS.AccountStatus.NONE);

        vm.prank(spender);
        assertTrue(spPrime.transferFrom(bob, alice, 100e6));

        assertEq(spPrime.balanceOf(alice), 700e6);
        assertEq(spPrime.balanceOf(bob),   300e6);
    }

}
