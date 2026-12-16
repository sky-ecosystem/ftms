// SPDX-License-Identifier: AGPL-3.0-or-later
pragma solidity ^0.8.34;

import { IERC20 } from "../lib/oz/contracts/token/ERC20/IERC20.sol";

import { TestBase } from "./TestBase.t.sol";

import { IFTMS } from "../src/IFTMS.sol";

contract ClaimTests is TestBase {

    address internal caller = makeAddr("caller");
    address internal user   = makeAddr("user");

    function setUp() public override virtual {
        super.setUp();

        vm.label(user, "user");
    }

    function _createClaimable() internal {
        _setAccountStatus(user, IFTMS.AccountStatus.REGISTERED);

        _requestDeposit(user, 1_000_000e6);
        _requestDepositCancellation(user, 0, spUSDC.convertToShares(1_000_000e6));

        _setAccountStatus(user, IFTMS.AccountStatus.FROZEN);

        _processPendingDepositCancellations(1);

        _setAccountStatus(user, IFTMS.AccountStatus.NONE);
    }

    function test_claim_callerFrozen() external {
        _createClaimable();

        _setAccountStatus(caller, IFTMS.AccountStatus.FROZEN);

        vm.expectRevert(IFTMS.AccountFrozen.selector);
        vm.prank(caller);
        spPrime.claim(user);

        _setAccountStatus(caller, IFTMS.AccountStatus.NONE);

        vm.prank(caller);
        spPrime.claim(user);
    }

    function test_claim_recipientFrozen() external {
        _createClaimable();

        _setAccountStatus(user, IFTMS.AccountStatus.FROZEN);

        vm.expectRevert(IFTMS.AccountFrozen.selector);
        vm.prank(caller);
        spPrime.claim(user);

        _setAccountStatus(user, IFTMS.AccountStatus.NONE);

        vm.prank(caller);
        spPrime.claim(user);
    }

    function test_claim_nothingToClaim() external {
        vm.expectRevert(IFTMS.NothingToClaim.selector);
        vm.prank(caller);
        spPrime.claim(user);
    }

    function test_claim_transferAmountExceedsBalanceBoundary() external {
        _createClaimable();

        // spPrime has 1 less than claimable amount
        deal(address(spUSDC), address(spPrime), spUSDC.convertToShares(1_000_000e6) - 1);

        vm.expectRevert("SparkVault/insufficient-balance");
        vm.prank(caller);
        spPrime.claim(user);

        // spPrime has the full claimable amount
        deal(address(spUSDC), address(spPrime), spUSDC.convertToShares(1_000_000e6));

        vm.expectEmit(address(spPrime));
        emit IFTMS.Claim(user, spUSDC.convertToShares(1_000_000e6));

        vm.prank(caller);
        spPrime.claim(user);
    }

    function test_claim_transferFails() external {
        _createClaimable();

        // Owner is still unable to receive the savings shares (e.g. blacklisted)
        vm.mockCallRevert(
            address(spUSDC),
            abi.encodeWithSelector(IERC20.transfer.selector, user, spUSDC.convertToShares(1_000_000e6)),
            ""
        );

        vm.expectRevert(bytes(""));
        vm.prank(caller);
        spPrime.claim(user);
    }

    function test_claim_fromDepositCancellation() external {
        _setAccountStatus(user, IFTMS.AccountStatus.REGISTERED);

        _requestDeposit(user, 1_000_000e6);
        _requestDepositCancellation(user, 0, spUSDC.convertToShares(1_000_000e6));

        vaultState.availableLiquidValue += 1_000_000e6 - 1;

        vaultState.depositRequests.length += 1;

        vaultState.depositCancellationRequests.pendingShareValue += 1_000_000e6 - 1;
        vaultState.depositCancellationRequests.length            += 1;

        AccountBalances memory userBalances = AccountBalances({
            account           : user,
            assets            : 0,
            shareValue        : 0,
            savingsShareValue : 0,
            claimableAssetsOf : 0
        });

        AccountBalances memory vaultBalances = AccountBalances({
            account           : address(spPrime),
            assets            : 0,
            shareValue        : 0,
            savingsShareValue : 1_000_000e6 - 1,
            claimableAssetsOf : 0
        });

        _assertVaultState();
        _assertAccountBalances(userBalances);
        _assertAccountBalances(vaultBalances);

        // Transferring to the owner fails, so savings shares are kept in the vault as claimable
        vm.mockCallRevert(
            address(spUSDC),
            abi.encodeWithSelector(IERC20.transfer.selector, user, spUSDC.convertToShares(1_000_000e6)),
            ""
        );

        vm.expectEmit(address(spPrime));
        emit IFTMS.ClaimableAssetsIncreased(user, spUSDC.convertToShares(1_000_000e6));

        _processPendingDepositCancellations(1);

        vaultState.totalClaimable       += 1_000_000e6 - 1;
        vaultState.availableLiquidValue -= 1_000_000e6 - 1;

        vaultState.depositCancellationRequests.pendingShareValue  = 0;
        vaultState.depositCancellationRequests.length            -= 1;
        vaultState.depositCancellationRequests.processedCount    += 1;

        userBalances.claimableAssetsOf = 1_000_000e6 - 1;

        vaultBalances.savingsShareValue = 1_000_000e6 - 1;

        _assertVaultState();
        _assertAccountBalances(userBalances);
        _assertAccountBalances(vaultBalances);

        // User claims their assets

        vm.clearMockedCalls();

        vm.expectEmit(address(spPrime));
        emit IFTMS.Claim(user, spUSDC.convertToShares(1_000_000e6));

        vm.prank(caller);
        spPrime.claim(user);

        vaultState.totalClaimable = 0;

        userBalances.savingsShareValue = 1_000_000e6 - 1;
        userBalances.claimableAssetsOf = 0;

        vaultBalances.savingsShareValue = 0;

        _assertVaultState();
        _assertAccountBalances(userBalances);
        _assertAccountBalances(vaultBalances);
    }

    function test_claim_fromRedeem() external {
        _setAccountStatus(user, IFTMS.AccountStatus.REGISTERED);

        _requestDeposit(user, 1_000_000e6);
        _processPendingDeposits();
        _requestRedeem(user,  spPrime.convertReferenceValueToShares(500_000e6));

        vaultState.availableCapacityValue -= 1_000_000e6 - 1;
        vaultState.availableLiquidValue   += 1_000_000e6 - 1;
        vaultState.totalValue             += 1_000_000e6 - 1;

        vaultState.depositRequests.processedCount += 1;

        vaultState.redeemRequests.pendingShareValue += 500_000e6;
        vaultState.redeemRequests.length            += 1;

        AccountBalances memory userBalances = AccountBalances({
            account           : user,
            assets            : 0,
            shareValue        : 500_000e6 - 1,
            savingsShareValue : 0,
            claimableAssetsOf : 0
        });

        AccountBalances memory vaultBalances = AccountBalances({
            account           : address(spPrime),
            assets            : 0,
            shareValue        : 500_000e6,
            savingsShareValue : 1_000_000e6 - 1,
            claimableAssetsOf : 0
        });

        _assertVaultState();
        _assertAccountBalances(userBalances);
        _assertAccountBalances(vaultBalances);

        // Transferring to the owner fails, so savings shares are kept in the vault as claimable
        vm.mockCallRevert(
            address(spUSDC),
            abi.encodeWithSelector(IERC20.transfer.selector, user, spUSDC.convertToShares(500_000e6)),
            ""
        );

        vm.expectEmit(address(spPrime));
        emit IFTMS.ClaimableAssetsIncreased(user, spUSDC.convertToShares(500_000e6));

        _processPendingRedeems(1);

        vaultState.availableCapacityValue += 500_000e6;
        vaultState.availableLiquidValue   -= 500_000e6;
        vaultState.totalValue             -= 500_000e6;
        vaultState.totalClaimable         += 500_000e6 - 1;

        vaultState.redeemRequests.pendingShareValue  = 0;
        vaultState.redeemRequests.length            -= 1;
        vaultState.redeemRequests.processedCount    += 1;

        userBalances.claimableAssetsOf = 500_000e6 - 1;

        vaultBalances.shareValue        = 0;
        vaultBalances.savingsShareValue = 1_000_000e6 - 1;

        _assertVaultState();
        _assertAccountBalances(userBalances);
        _assertAccountBalances(vaultBalances);
        // User claims their assets

        vm.clearMockedCalls();

        vm.expectEmit(address(spPrime));
        emit IFTMS.Claim(user, spUSDC.convertToShares(500_000e6));

        vm.prank(caller);
        spPrime.claim(user);

        vaultState.totalClaimable = 0;

        userBalances.savingsShareValue = 500_000e6 - 1;
        userBalances.claimableAssetsOf = 0;

        vaultBalances.savingsShareValue = 500_000e6 - 1;

        _assertVaultState();
        _assertAccountBalances(userBalances);
        _assertAccountBalances(vaultBalances);
    }


    function test_claim_claimableAssetsAreReserved() external {
        address other = makeAddr("other");

        _setAccountStatus(user,  IFTMS.AccountStatus.REGISTERED);
        _setAccountStatus(other, IFTMS.AccountStatus.REGISTERED);

        uint256 assets = spUSDC.convertToShares(1_000_000e6);

        _requestDeposit(user, 1_000_000e6);
        _requestDepositCancellation(user, 0, assets);

        vm.mockCallRevert(
            address(spUSDC),
            abi.encodeWithSelector(IERC20.transfer.selector, user, assets),
            ""
        );

        _processPendingDepositCancellations(1);

        vm.clearMockedCalls();

        assertEq(spPrime.totalClaimable(),           assets);
        assertEq(spUSDC.balanceOf(address(spPrime)), assets);

        // Claimable assets are neither liquidity nor takeable.
        assertEq(spPrime.availableLiquidAssets(), 0);

        vm.expectRevert(IFTMS.InsufficientAssets.selector);
        _take(1);

        // Only the new deposit can be taken or used for cancellations.
        uint256 otherAssets = spUSDC.convertToShares(500_000e6);

        _requestDeposit(other, 500_000e6);
        _requestDepositCancellation(other, 1, otherAssets);

        assertEq(spPrime.availableLiquidAssets(), otherAssets);

        vm.expectRevert(IFTMS.InsufficientAssets.selector);
        _take(otherAssets + 1);

        _take(otherAssets);

        _processPendingDepositCancellations(1);

        assertEq(spPrime.pendingCancelledDepositAssets(), otherAssets);
        assertEq(spUSDC.balanceOf(other),                  0);

        // The claim is still fully backed.
        spPrime.claim(user);

        assertEq(spUSDC.balanceOf(user),             assets);
        assertEq(spUSDC.balanceOf(address(spPrime)), 0);
    }

}
