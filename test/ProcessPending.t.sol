// SPDX-License-Identifier: AGPL-3.0-or-later
pragma solidity ^0.8.34;

import { IERC20 } from "../lib/oz/contracts/token/ERC20/IERC20.sol";

import { IFTMS } from "../src/IFTMS.sol";

import { TestBase, ISparkVaultLike } from "./TestBase.t.sol";

abstract contract ProcessPendingTests is TestBase {

    function setUp() public override virtual {
        super.setUp();

        skip(365 days);

        vaultState.availableCapacityValue = spPrime.convertSharesToReferenceValue(VAULT_CAPACITY);
    }

}

contract ProcessPendingDepositsTests is ProcessPendingTests {

    address internal ali = makeAddr("ali");
    address internal bob = makeAddr("bob");
    address internal cam = makeAddr("cam");

    AccountBalances internal aliBalances;
    AccountBalances internal bobBalances;
    AccountBalances internal camBalances;
    AccountBalances internal vaultBalances;

    function setUp() public override {
        super.setUp();

        vm.label(ali, "ali");
        vm.label(bob, "bob");
        vm.label(cam, "cam");

        _setAccountStatus(ali, IFTMS.AccountStatus.REGISTERED);
        _setAccountStatus(bob, IFTMS.AccountStatus.REGISTERED);
        _setAccountStatus(cam, IFTMS.AccountStatus.REGISTERED);

        _requestDeposit(ali, 100_000e6);    // Will be cancelled
        _requestDeposit(bob, 200_000e6);    // Will be cancelled
        _requestDeposit(cam, 300_000e6);    // Will be cancelled
        _requestDeposit(ali, 400_000e6);    // Will be filled
        _requestDeposit(bob, 500_000e6);    // Will be filled
        _requestDeposit(cam, 600_000e6);    // Will be cancelled
        _requestDeposit(ali, 700_000e6);    // Will be filled
        _requestDeposit(bob, 800_000e6);    // Will be filled
        _requestDeposit(cam, 900_000e6);    // Will be cancelled
        _requestDeposit(ali, 1_000_000e6);  // Will be partially filled

        _requestDepositCancellation(ali, 0, spUSDC.convertToShares(100_000e6));
        _requestDepositCancellation(bob, 1, spUSDC.convertToShares(200_000e6));
        _requestDepositCancellation(cam, 2, spUSDC.convertToShares(300_000e6));
        _requestDepositCancellation(cam, 5, spUSDC.convertToShares(600_000e6));
        _requestDepositCancellation(cam, 8, spUSDC.convertToShares(900_000e6));

        uint256 depositedAssets = 5_500_000e6;

        uint256 pendingDepositAssets = 400_000e6 + 500_000e6 + 700_000e6 + 800_000e6 + 1_000_000e6;

        uint256 pendingDepositCancellationAssets = 100_000e6 + 200_000e6 + 300_000e6 + 600_000e6 + 900_000e6;

        uint256 targetAssets = 400_000e6 + 500_000e6 + 700_000e6 + 800_000e6 + 200_000e6;  // Only 200k of the last 1MM deposit

        _setCapacity(spPrime.convertReferenceValueToShares(targetAssets));

        vaultState.availableCapacityValue  = targetAssets - 1;
        vaultState.availableLiquidValue   += depositedAssets - 5;

        vaultState.depositRequests.pendingShareValue += pendingDepositAssets - 3;
        vaultState.depositRequests.length            += 10;

        vaultState.depositCancellationRequests.pendingShareValue += pendingDepositCancellationAssets - 3;
        vaultState.depositCancellationRequests.length            += 5;

        aliBalances = AccountBalances({
            account           : ali,
            assets            : 0,
            shareValue        : 0,
            savingsShareValue : 0,
            claimableAssetsOf : 0
        });

        bobBalances = AccountBalances({
            account           : bob,
            assets            : 0,
            shareValue        : 0,
            savingsShareValue : 0,
            claimableAssetsOf : 0
        });

        camBalances = AccountBalances({
            account           : cam,
            assets            : 0,
            shareValue        : 0,
            savingsShareValue : 0,
            claimableAssetsOf : 0
        });

        vaultBalances = AccountBalances({
            account           : address(spPrime),
            assets            : 0,
            shareValue        : 0,
            savingsShareValue : depositedAssets - 5,
            claimableAssetsOf : 0
        });

        _assertVaultState();

        _assertAccountBalances(aliBalances);
        _assertAccountBalances(bobBalances);
        _assertAccountBalances(camBalances);
        _assertAccountBalances(vaultBalances);

        for (uint256 i = 0; i < 3; i++) {
            _assertEmptyDepositRequest(i);
        }

        _assertDepositRequest(3, ali, 400_000e6 - 1);
        _assertDepositRequest(4, bob, 500_000e6 - 1);

        _assertEmptyDepositRequest(5);

        _assertDepositRequest(6, ali, 700_000e6 - 1);
        _assertDepositRequest(7, bob, 800_000e6 - 1);

        _assertEmptyDepositRequest(8);

        _assertDepositRequest(9, ali, 1_000_000e6 - 1);
    }

    // Failure tests

    function test_processPendingDeposits_isPaused() external {
        _pause();

        vm.expectRevert(IFTMS.IsPaused.selector);
        vm.prank(operator);
        spPrime.processPendingDeposits(type(uint256).max, type(uint256).max);
    }

    function test_processPendingDeposits_accountNotRegistered() external {
        _setAccountStatus(bob, IFTMS.AccountStatus.NONE);

        vm.expectRevert(IFTMS.AccountNotRegistered.selector);
        vm.prank(operator);
        spPrime.processPendingDeposits(type(uint256).max, type(uint256).max);

        _setAccountStatus(bob, IFTMS.AccountStatus.FROZEN);

        vm.expectRevert(IFTMS.AccountNotRegistered.selector);
        vm.prank(operator);
        spPrime.processPendingDeposits(type(uint256).max, type(uint256).max);
    }

    // Success tests

    function test_processPendingDeposits_accountNotRegisteredNoRemainingAssets() external {
        _setAccountStatus(ali, IFTMS.AccountStatus.NONE);

        // Processing stops at ali's request before checking her status, as no assets remain.
        _processPendingDeposits(0, type(uint256).max);

        assertEq(spPrime.processedDepositCount(), 3);
        assertEq(spPrime.totalSupply(),           0);

        _assertDepositRequest(3, ali, 400_000e6 - 1);
    }

    function test_processPendingDeposits_infiniteMaxAssets_infiniteMaxRequests() external {
        vm.expectEmit(address(spPrime));
        emit IFTMS.ProcessPendingDeposits(operator, type(uint256).max, type(uint256).max);

        // Deposit Request 3

        vm.expectEmit(address(spPrime));
        emit IERC20.Transfer(address(0), ali, spPrime.convertReferenceValueToShares(400_000e6) - 1);

        vm.expectEmit(address(spPrime));
        emit IFTMS.Deposit(3, ali, spUSDC.convertToShares(400_000e6), 400_000e6 - 1, spPrime.convertReferenceValueToShares(400_000e6) - 1);

        // Deposit Request 4

        vm.expectEmit(address(spPrime));
        emit IERC20.Transfer(address(0), bob, spPrime.convertReferenceValueToShares(500_000e6) - 1);

        vm.expectEmit(address(spPrime));
        emit IFTMS.Deposit(4, bob, spUSDC.convertToShares(500_000e6), 500_000e6 - 1, spPrime.convertReferenceValueToShares(500_000e6) - 1);

        // Deposit Request 6

        vm.expectEmit(address(spPrime));
        emit IERC20.Transfer(address(0), ali, spPrime.convertReferenceValueToShares(700_000e6) - 1);

        vm.expectEmit(address(spPrime));
        emit IFTMS.Deposit(6, ali, spUSDC.convertToShares(700_000e6), 700_000e6 - 1, spPrime.convertReferenceValueToShares(700_000e6) - 1);

        // Deposit Request 7

        vm.expectEmit(address(spPrime));
        emit IERC20.Transfer(address(0), bob, spPrime.convertReferenceValueToShares(800_000e6) - 1);

        vm.expectEmit(address(spPrime));
        emit IFTMS.Deposit(7, bob, spUSDC.convertToShares(800_000e6), 800_000e6 - 1, spPrime.convertReferenceValueToShares(800_000e6) - 1);

        // Deposit Request 9 (Partial)

        vm.expectEmit(address(spPrime));
        emit IERC20.Transfer(address(0), ali, spPrime.convertReferenceValueToShares(200_000e6));

        vm.expectEmit(address(spPrime));
        emit IFTMS.Deposit(9, ali, spUSDC.convertToShares(200_000e6) + 1, 200_000e6, spPrime.convertReferenceValueToShares(200_000e6));

        vm.prank(operator);
        spPrime.processPendingDeposits(type(uint256).max, type(uint256).max);

        uint256 assetsDeposited = 400_000e6 + 500_000e6 + 700_000e6 + 800_000e6 + 200_000e6;  // Only ~200k of the last 1MM deposit

        vaultState.rho                     = vm.getBlockTimestamp();
        vaultState.chi                     = 1.049999999999999999961070145e27;
        vaultState.totalValue             += assetsDeposited - 7;
        vaultState.availableCapacityValue -= assetsDeposited - 7;

        vaultState.depositRequests.pendingShareValue -= assetsDeposited - 1;
        vaultState.depositRequests.length            -= 9;
        vaultState.depositRequests.processedCount    += 9;

        aliBalances.shareValue += 400_000e6 + 700_000e6 + 200_000e6 - 4;
        bobBalances.shareValue += 500_000e6 + 800_000e6 - 4;

        _assertVaultState();
        _assertAccountBalances(aliBalances);
        _assertAccountBalances(bobBalances);
        _assertAccountBalances(camBalances);
        _assertAccountBalances(vaultBalances);

        for (uint256 i = 0; i < 9; i++) {
            vm.expectRevert(IFTMS.InvalidRequestId.selector);
            spPrime.getPendingDepositRequest(i);
        }

        _assertDepositRequest(9, ali, 800_000e6 - 2);
    }

    function test_processPendingDeposits_infiniteMaxAssets_limitedMaxRequests() external {
        uint256 maxRequests = 6;

        vm.expectEmit(address(spPrime));
        emit IFTMS.ProcessPendingDeposits(operator, type(uint256).max, maxRequests);

        // Deposit Request 3

        vm.expectEmit(address(spPrime));
        emit IERC20.Transfer(address(0), ali, spPrime.convertReferenceValueToShares(400_000e6) - 1);

        vm.expectEmit(address(spPrime));
        emit IFTMS.Deposit(3, ali, spUSDC.convertToShares(400_000e6), 400_000e6 - 1, spPrime.convertReferenceValueToShares(400_000e6) - 1);

        // Deposit Request 4

        vm.expectEmit(address(spPrime));
        emit IERC20.Transfer(address(0), bob, spPrime.convertReferenceValueToShares(500_000e6) - 1);

        vm.expectEmit(address(spPrime));
        emit IFTMS.Deposit(4, bob, spUSDC.convertToShares(500_000e6), 500_000e6 - 1, spPrime.convertReferenceValueToShares(500_000e6) - 1);

        // First 3 are cancelled/empty deposits, so this fills 2 deposits, then skips 1 cancelled deposit.
        vm.prank(operator);
        spPrime.processPendingDeposits(type(uint256).max, maxRequests);

        uint256 assetsDeposited = 400_000e6 + 500_000e6;  // Only first 2 uncancelled deposits

        vaultState.rho                     = vm.getBlockTimestamp();
        vaultState.chi                     = 1.049999999999999999961070145e27;
        vaultState.totalValue             += assetsDeposited - 4;
        vaultState.availableCapacityValue -= assetsDeposited - 3;

        vaultState.depositRequests.pendingShareValue -= assetsDeposited - 1;
        vaultState.depositRequests.length            -= 6;
        vaultState.depositRequests.processedCount    += 6;

        aliBalances.shareValue += 400_000e6 - 2;
        bobBalances.shareValue += 500_000e6 - 2;

        _assertVaultState();
        _assertAccountBalances(aliBalances);
        _assertAccountBalances(bobBalances);
        _assertAccountBalances(camBalances);
        _assertAccountBalances(vaultBalances);

        for (uint256 i = 0; i < 6; i++) {
            vm.expectRevert(IFTMS.InvalidRequestId.selector);
            spPrime.getPendingDepositRequest(i);
        }

        _assertDepositRequest(6, ali, 700_000e6 - 1);
        _assertDepositRequest(7, bob, 800_000e6 - 1);

        _assertEmptyDepositRequest(8);

        _assertDepositRequest(9, ali, 1_000_000e6 - 1);
    }

    function test_processPendingDeposits_limitedMaxAssets_infiniteMaxRequests() external {
        uint256 maxSavingsShares = spUSDC.convertToShares(1_200_000e6);

        vm.expectEmit(address(spPrime));
        emit IFTMS.ProcessPendingDeposits(operator, maxSavingsShares, type(uint256).max);

        // Deposit Request 3

        vm.expectEmit(address(spPrime));
        emit IERC20.Transfer(address(0), ali, spPrime.convertReferenceValueToShares(400_000e6) - 1);

        vm.expectEmit(address(spPrime));
        emit IFTMS.Deposit(3, ali, spUSDC.convertToShares(400_000e6), 400_000e6 - 1, spPrime.convertReferenceValueToShares(400_000e6) - 1);

        // Deposit Request 4

        vm.expectEmit(address(spPrime));
        emit IERC20.Transfer(address(0), bob, spPrime.convertReferenceValueToShares(500_000e6) - 1);

        vm.expectEmit(address(spPrime));
        emit IFTMS.Deposit(4, bob, spUSDC.convertToShares(500_000e6), 500_000e6 - 1, spPrime.convertReferenceValueToShares(500_000e6) - 1);

        // Deposit Request 6 (Partial)

        vm.expectEmit(address(spPrime));
        emit IERC20.Transfer(address(0), ali, spPrime.convertReferenceValueToShares(300_000e6));

        vm.expectEmit(address(spPrime));
        emit IFTMS.Deposit(6, ali, spUSDC.convertToShares(300_000e6) + 1, 300_000e6, spPrime.convertReferenceValueToShares(300_000e6));

        vm.prank(operator);
        spPrime.processPendingDeposits(maxSavingsShares, type(uint256).max);

        uint256 assetsDeposited = 400_000e6 + 500_000e6 + 300_000e6;  // Only ~300k of the third uncancelled 700k deposit

        vaultState.rho                     = vm.getBlockTimestamp();
        vaultState.chi                     = 1.049999999999999999961070145e27;
        vaultState.totalValue             += assetsDeposited - 4;
        vaultState.availableCapacityValue -= assetsDeposited - 3;

        vaultState.depositRequests.pendingShareValue -= assetsDeposited - 1;
        vaultState.depositRequests.length            -= 6;
        vaultState.depositRequests.processedCount    += 6;

        aliBalances.shareValue += 400_000e6 + 300_000e6 - 2;
        bobBalances.shareValue += 500_000e6 - 2;

        _assertVaultState();
        _assertAccountBalances(aliBalances);
        _assertAccountBalances(bobBalances);
        _assertAccountBalances(camBalances);
        _assertAccountBalances(vaultBalances);

        for (uint256 i = 0; i < 6; i++) {
            vm.expectRevert(IFTMS.InvalidRequestId.selector);
            spPrime.getPendingDepositRequest(i);
        }

        _assertDepositRequest(6, ali, 400_000e6 - 2);  // Partial fill
        _assertDepositRequest(7, bob, 800_000e6 - 1);

        _assertEmptyDepositRequest(8);

        _assertDepositRequest(9, ali, 1_000_000e6 - 1);
    }

    function _getMaxDepositableAmount(uint256 requestAmount, uint256 maxSavingsShareValue, uint256 assetsDeposited) internal pure returns (uint256) {
        return assetsDeposited + requestAmount > maxSavingsShareValue
            ? maxSavingsShareValue - assetsDeposited
            : requestAmount;
    }

    function testFuzz_processPendingDeposits(uint256 maxSavingsShareValue, uint256 maxRequests) external {
        maxSavingsShareValue = _bound(maxSavingsShareValue, 0, 2 * vaultState.depositRequests.pendingShareValue);
        maxRequests          = _bound(maxRequests,          0, 2 * vaultState.depositRequests.length);

        vm.startPrank(operator);
        spPrime.processPendingDeposits(spUSDC.convertToShares(maxSavingsShareValue), maxRequests);
        vm.stopPrank();

        uint256 assetsDeposited;

        for (uint256 i = 0; i < maxRequests; ++i) {
            if (i == 3) {
                uint256 depositAmount = _getMaxDepositableAmount(400_000e6, maxSavingsShareValue, 0);

                aliBalances.shareValue += depositAmount;
                assetsDeposited        += depositAmount;

                if (depositAmount < 400_000e6) break;
            }

            if (i == 4) {
                uint256 depositAmount = _getMaxDepositableAmount(500_000e6, maxSavingsShareValue, assetsDeposited);

                bobBalances.shareValue += depositAmount;
                assetsDeposited        += depositAmount;

                if (depositAmount < 500_000e6) break;
            }

            if (i == 6) {
                uint256 depositAmount = _getMaxDepositableAmount(700_000e6, maxSavingsShareValue, assetsDeposited);

                aliBalances.shareValue += depositAmount;
                assetsDeposited        += depositAmount;

                if (depositAmount < 700_000e6) break;
            }

            if (i == 7) {
                uint256 depositAmount = _getMaxDepositableAmount(800_000e6, maxSavingsShareValue, assetsDeposited);

                bobBalances.shareValue += depositAmount;
                assetsDeposited        += depositAmount;

                if (depositAmount < 800_000e6) break;
            }

            if (i == 9) {
                uint256 depositAmount = _getMaxDepositableAmount(200_000e6, maxSavingsShareValue, assetsDeposited);

                aliBalances.shareValue += depositAmount;
                assetsDeposited        += depositAmount;

                break;  // Last deposit request can never be entirely fulfilled.
            }

            --vaultState.depositRequests.length;
            ++vaultState.depositRequests.processedCount;

            if (vaultState.depositRequests.length == 0) break;
        }

        vaultState.rho          = vm.getBlockTimestamp();
        vaultState.chi          = 1.049999999999999999961070145e27;
        vaultState.totalValue  += assetsDeposited;

        if (vaultState.availableCapacityValue < assetsDeposited) {
            vaultState.availableCapacityValue = 0;
        } else {
            vaultState.availableCapacityValue -= assetsDeposited;
        }

        if (vaultState.depositRequests.pendingShareValue < assetsDeposited) {
            vaultState.depositRequests.pendingShareValue = 0;
        } else {
            vaultState.depositRequests.pendingShareValue -= assetsDeposited;
        }

        _assertVaultState(10);
        _assertAccountBalances(aliBalances,   10);
        _assertAccountBalances(bobBalances,   10);
        _assertAccountBalances(camBalances,   10);
        _assertAccountBalances(vaultBalances, 10);
    }

    function test_processPendingDeposits_multipleCalls() external {
        uint256 maxSavingsShares = spUSDC.convertToShares(1_200_000e6);

        vm.expectEmit(address(spPrime));
        emit IFTMS.ProcessPendingDeposits(operator, maxSavingsShares, type(uint256).max);

        // Deposit Request 3

        vm.expectEmit(address(spPrime));
        emit IERC20.Transfer(address(0), ali, spPrime.convertReferenceValueToShares(400_000e6) - 1);

        vm.expectEmit(address(spPrime));
        emit IFTMS.Deposit(3, ali, spUSDC.convertToShares(400_000e6), 400_000e6 - 1, spPrime.convertReferenceValueToShares(400_000e6) - 1);

        // Deposit Request 4

        vm.expectEmit(address(spPrime));
        emit IERC20.Transfer(address(0), bob, spPrime.convertReferenceValueToShares(500_000e6) - 1);

        vm.expectEmit(address(spPrime));
        emit IFTMS.Deposit(4, bob, spUSDC.convertToShares(500_000e6), 500_000e6 - 1, spPrime.convertReferenceValueToShares(500_000e6) - 1);

        // Deposit Request 6 (Partial)

        vm.expectEmit(address(spPrime));
        emit IERC20.Transfer(address(0), ali, spPrime.convertReferenceValueToShares(300_000e6));

        vm.expectEmit(address(spPrime));
        emit IFTMS.Deposit(6, ali, spUSDC.convertToShares(300_000e6) + 1, 300_000e6, spPrime.convertReferenceValueToShares(300_000e6));

        vm.prank(operator);
        spPrime.processPendingDeposits(maxSavingsShares, type(uint256).max);

        uint256 assetsDeposited = 400_000e6 + 500_000e6 + 300_000e6;  // Only ~300k of the Request 6 700k deposit

        vaultState.rho                     = vm.getBlockTimestamp();
        vaultState.chi                     = 1.049999999999999999961070145e27;
        vaultState.totalValue             += assetsDeposited - 4;
        vaultState.availableCapacityValue -= assetsDeposited - 3;

        vaultState.depositRequests.pendingShareValue -= assetsDeposited - 1;
        vaultState.depositRequests.length            -= 6;
        vaultState.depositRequests.processedCount    += 6;

        aliBalances.shareValue += 400_000e6 + 300_000e6 - 2;
        bobBalances.shareValue += 500_000e6 - 2;

        _assertVaultState();
        _assertAccountBalances(aliBalances);
        _assertAccountBalances(bobBalances);
        _assertAccountBalances(camBalances);
        _assertAccountBalances(vaultBalances);

        for (uint256 i = 0; i < 6; i++) {
            vm.expectRevert(IFTMS.InvalidRequestId.selector);
            spPrime.getPendingDepositRequest(i);
        }

        _assertDepositRequest(6, ali, 400_000e6 - 2);  // Partial fill
        _assertDepositRequest(7, bob, 800_000e6 - 1);

        _assertEmptyDepositRequest(8);

        _assertDepositRequest(9, ali, 1_000_000e6 - 1);

        // Deposit Request 6 (Remainder)

        vm.expectEmit(address(spPrime));
        emit IERC20.Transfer(address(0), ali, spPrime.convertReferenceValueToShares(400_000e6) - 2);

        vm.expectEmit(address(spPrime));
        emit IFTMS.Deposit(6, ali, spUSDC.convertToShares(400_000e6) - 1, 400_000e6 - 2, spPrime.convertReferenceValueToShares(400_000e6) - 2);

        // Deposit Request 7

        vm.expectEmit(address(spPrime));
        emit IERC20.Transfer(address(0), bob, spPrime.convertReferenceValueToShares(800_000e6) - 1);

        vm.expectEmit(address(spPrime));
        emit IFTMS.Deposit(7, bob, spUSDC.convertToShares(800_000e6), 800_000e6 - 1, spPrime.convertReferenceValueToShares(800_000e6) - 1);

        // Deposit Request 9 (Partial)

        vm.expectEmit(address(spPrime));
        emit IERC20.Transfer(address(0), ali, spPrime.convertReferenceValueToShares(200_000e6) + 3);

        vm.expectEmit(address(spPrime));
        emit IFTMS.Deposit(9, ali, spUSDC.convertToShares(200_000e6) + 3, 200_000e6 + 3, spPrime.convertReferenceValueToShares(200_000e6) + 3);

        vm.prank(operator);
        spPrime.processPendingDeposits(type(uint256).max, type(uint256).max);

        assetsDeposited = 400_000e6 + 800_000e6 + 200_000e6;  // Remaining ~400k of request 6, then only ~200k of the last 1MM deposit

        vaultState.totalValue             += assetsDeposited - 1;
        vaultState.availableCapacityValue -= assetsDeposited - 2;

        vaultState.depositRequests.pendingShareValue -= assetsDeposited + 2;
        vaultState.depositRequests.length            -= 3;
        vaultState.depositRequests.processedCount    += 3;

        aliBalances.shareValue += 400_000e6 + 200_000e6;
        bobBalances.shareValue += 800_000e6 - 2;

        _assertVaultState();
        _assertAccountBalances(aliBalances);
        _assertAccountBalances(bobBalances);
        _assertAccountBalances(camBalances);
        _assertAccountBalances(vaultBalances);

        for (uint256 i = 0; i < 9; i++) {
            vm.expectRevert(IFTMS.InvalidRequestId.selector);
            spPrime.getPendingDepositRequest(i);
        }

        _assertDepositRequest(9, ali, 800_000e6 - 4);
    }

}

contract ProcessPendingDepositsCancellationsTests is ProcessPendingTests {

    address internal ali = makeAddr("ali");
    address internal bob = makeAddr("bob");
    address internal cam = makeAddr("cam");

    AccountBalances internal aliBalances;
    AccountBalances internal bobBalances;
    AccountBalances internal camBalances;
    AccountBalances internal vaultBalances;

    mapping(address => mapping(uint256 => bool)) internal amountToBeProcessed;

    function setUp() public override {
        super.setUp();

        vm.label(ali, "ali");
        vm.label(bob, "bob");
        vm.label(cam, "cam");

        _setAccountStatus(ali, IFTMS.AccountStatus.REGISTERED);
        _setAccountStatus(bob, IFTMS.AccountStatus.REGISTERED);
        _setAccountStatus(cam, IFTMS.AccountStatus.REGISTERED);

        _requestDeposit(ali, 100_000e6);
        _requestDeposit(bob, 200_000e6);
        _requestDeposit(cam, 300_000e6);
        _requestDeposit(ali, 400_000e6);
        _requestDeposit(bob, 500_000e6);
        _requestDeposit(cam, 600_000e6);
        _requestDeposit(ali, 700_000e6);
        _requestDeposit(bob, 800_000e6);
        _requestDeposit(cam, 900_000e6);
        _requestDeposit(ali, 1_000_000e6);

        _requestDepositCancellation(ali, 0, spUSDC.convertToShares(100_000e6));  // Will fail
        _requestDepositCancellation(bob, 1, spUSDC.convertToShares(200_000e6));
        _requestDepositCancellation(cam, 2, spUSDC.convertToShares(300_000e6));
        _requestDepositCancellation(ali, 3, spUSDC.convertToShares(400_000e6));  // Will fail
        _requestDepositCancellation(bob, 4, spUSDC.convertToShares(500_000e6));  // Will fail
        _requestDepositCancellation(cam, 5, spUSDC.convertToShares(600_000e6));
        _requestDepositCancellation(ali, 6, spUSDC.convertToShares(700_000e6));  // Will fail
        _requestDepositCancellation(bob, 7, spUSDC.convertToShares(800_000e6));  // Will fail
        _requestDepositCancellation(cam, 8, spUSDC.convertToShares(900_000e6));
        _requestDepositCancellation(ali, 9, spUSDC.convertToShares(1_000_000e6));

        uint256 depositedAssets = 5_500_000e6;

        vaultState.availableLiquidValue += depositedAssets - 5;

        vaultState.depositRequests.length += 10;

        vaultState.depositCancellationRequests.pendingShareValue += depositedAssets - 5;
        vaultState.depositCancellationRequests.length            += 10;

        aliBalances = AccountBalances({
            account           : ali,
            assets            : 0,
            shareValue        : 0,
            savingsShareValue : 0,
            claimableAssetsOf : 0
        });

        bobBalances = AccountBalances({
            account           : bob,
            assets            : 0,
            shareValue        : 0,
            savingsShareValue : 0,
            claimableAssetsOf : 0
        });

        camBalances = AccountBalances({
            account           : cam,
            assets            : 0,
            shareValue        : 0,
            savingsShareValue : 0,
            claimableAssetsOf : 0
        });

        vaultBalances = AccountBalances({
            account           : address(spPrime),
            assets            : 0,
            shareValue        : 0,
            savingsShareValue : depositedAssets - 5,
            claimableAssetsOf : 0
        });

        _assertVaultState();

        _assertAccountBalances(aliBalances);
        _assertAccountBalances(bobBalances);
        _assertAccountBalances(camBalances);
        _assertAccountBalances(vaultBalances);

        for (uint256 i = 0; i < 10; i++) {
            _assertEmptyDepositRequest(i);
        }

        _assertDepositCancellationRequest(0, ali, 100_000e6 - 1);
        _assertDepositCancellationRequest(1, bob, 200_000e6 - 1);
        _assertDepositCancellationRequest(2, cam, 300_000e6 - 1);
        _assertDepositCancellationRequest(3, ali, 400_000e6 - 1);
        _assertDepositCancellationRequest(4, bob, 500_000e6 - 1);
        _assertDepositCancellationRequest(5, cam, 600_000e6 - 1);
        _assertDepositCancellationRequest(6, ali, 700_000e6 - 1);
        _assertDepositCancellationRequest(7, bob, 800_000e6 - 1);
        _assertDepositCancellationRequest(8, cam, 900_000e6 - 1);
        _assertDepositCancellationRequest(9, ali, 1_000_000e6 - 1);
    }

    function test_processPendingDepositCancellations_whilePaused() external {
        _pause();

        vm.prank(operator);
        spPrime.processPendingDepositCancellations(type(uint256).max, type(uint256).max);
    }

    function test_processPendingDepositCancellations_skipsDirectTransferForUnregisteredOwner() external {
        // Set ali to NONE and bob to FROZEN without any mockCallRevert:
        // _sendAssets must skip the direct transfer to the owner and credit claimableAssetsOf.
        _setAccountStatus(ali, IFTMS.AccountStatus.NONE);
        _setAccountStatus(bob, IFTMS.AccountStatus.FROZEN);

        vm.expectEmit(address(spPrime));
        emit IFTMS.ClaimableAssetsIncreased(ali, spUSDC.convertToShares(100_000e6));

        vm.expectEmit(address(spPrime));
        emit IFTMS.DepositCancellation(0, ali, spUSDC.convertToShares(100_000e6));

        vm.expectEmit(address(spPrime));
        emit IFTMS.ClaimableAssetsIncreased(bob, spUSDC.convertToShares(200_000e6));

        vm.expectEmit(address(spPrime));
        emit IFTMS.DepositCancellation(1, bob, spUSDC.convertToShares(200_000e6));

        _processPendingDepositCancellations(2);

        vaultState.totalClaimable       += 100_000e6 + 200_000e6 - 1;
        vaultState.availableLiquidValue -= 100_000e6 + 200_000e6;

        vaultState.depositCancellationRequests.pendingShareValue -= 100_000e6 + 200_000e6;
        vaultState.depositCancellationRequests.length            -= 2;
        vaultState.depositCancellationRequests.processedCount    += 2;

        aliBalances.claimableAssetsOf += 100_000e6 - 1;

        bobBalances.claimableAssetsOf += 200_000e6 - 1;

        _assertVaultState();

        _assertAccountBalances(aliBalances);
        _assertAccountBalances(bobBalances);
        _assertAccountBalances(camBalances);
        _assertAccountBalances(vaultBalances);

        vm.expectRevert(IFTMS.InvalidRequestId.selector);
        spPrime.getPendingDepositCancellationRequest(0);

        vm.expectRevert(IFTMS.InvalidRequestId.selector);
        spPrime.getPendingDepositCancellationRequest(1);
    }

    function _setupMockCallReverts() internal {
        vm.mockCallRevert(
            address(spUSDC),
            abi.encodeWithSelector(IERC20.transfer.selector, ali, spUSDC.convertToShares(100_000e6)),
            ""
        );

        vm.mockCallRevert(
            address(spUSDC),
            abi.encodeWithSelector(IERC20.transfer.selector, ali, spUSDC.convertToShares(400_000e6)),
            ""
        );

        vm.mockCallRevert(
            address(spUSDC),
            abi.encodeWithSelector(IERC20.transfer.selector, bob, spUSDC.convertToShares(500_000e6)),
            ""
        );

        vm.mockCallRevert(
            address(spUSDC),
            abi.encodeWithSelector(IERC20.transfer.selector, ali, spUSDC.convertToShares(700_000e6)),
            ""
        );

        vm.mockCallRevert(
            address(spUSDC),
            abi.encodeWithSelector(IERC20.transfer.selector, bob, spUSDC.convertToShares(800_000e6)),
            ""
        );
    }

    function test_processPendingDepositCancellations_infiniteMaxAssets_infiniteMaxRequests() external {
        _setupMockCallReverts();

        vm.expectEmit(address(spPrime));
        emit IFTMS.ProcessPendingDepositCancellations(operator, type(uint256).max, type(uint256).max);

        // Deposit Request 0

        vm.expectEmit(address(spPrime));
        emit IFTMS.ClaimableAssetsIncreased(ali, spUSDC.convertToShares(100_000e6));

        vm.expectEmit(address(spPrime));
        emit IFTMS.DepositCancellation(0, ali, spUSDC.convertToShares(100_000e6));

        // Deposit Request 1

        vm.expectEmit(address(spPrime));
        emit IFTMS.DepositCancellation(1, bob, spUSDC.convertToShares(200_000e6));

        // Deposit Request 2

        vm.expectEmit(address(spPrime));
        emit IFTMS.DepositCancellation(2, cam, spUSDC.convertToShares(300_000e6));

        // Deposit Request 3

        vm.expectEmit(address(spPrime));
        emit IFTMS.ClaimableAssetsIncreased(ali, spUSDC.convertToShares(400_000e6));

        vm.expectEmit(address(spPrime));
        emit IFTMS.DepositCancellation(3, ali, spUSDC.convertToShares(400_000e6));

        // Deposit Request 4

        vm.expectEmit(address(spPrime));
        emit IFTMS.ClaimableAssetsIncreased(bob, spUSDC.convertToShares(500_000e6));

        vm.expectEmit(address(spPrime));
        emit IFTMS.DepositCancellation(4, bob, spUSDC.convertToShares(500_000e6));

        // Deposit Request 5

        vm.expectEmit(address(spPrime));
        emit IFTMS.DepositCancellation(5, cam, spUSDC.convertToShares(600_000e6));

        // Deposit Request 6

        vm.expectEmit(address(spPrime));
        emit IFTMS.ClaimableAssetsIncreased(ali, spUSDC.convertToShares(700_000e6));

        vm.expectEmit(address(spPrime));
        emit IFTMS.DepositCancellation(6, ali, spUSDC.convertToShares(700_000e6));

        // Deposit Request 7

        vm.expectEmit(address(spPrime));
        emit IFTMS.ClaimableAssetsIncreased(bob, spUSDC.convertToShares(800_000e6));

        vm.expectEmit(address(spPrime));
        emit IFTMS.DepositCancellation(7, bob, spUSDC.convertToShares(800_000e6));

        // Deposit Request 8

        vm.expectEmit(address(spPrime));
        emit IFTMS.DepositCancellation(8, cam, spUSDC.convertToShares(900_000e6));

        // Deposit Request 9

        vm.expectEmit(address(spPrime));
        emit IFTMS.DepositCancellation(9, ali, spUSDC.convertToShares(1_000_000e6));

        vm.prank(operator);
        spPrime.processPendingDepositCancellations(type(uint256).max, type(uint256).max);

        uint256 totalClaimable = 100_000e6 + 400_000e6 + 500_000e6 + 700_000e6 + 800_000e6;

        vaultState.totalClaimable        += totalClaimable - 3;
        vaultState.availableLiquidValue   = 0;

        vaultState.depositCancellationRequests.pendingShareValue  = 0;
        vaultState.depositCancellationRequests.length            -= 10;
        vaultState.depositCancellationRequests.processedCount    += 10;

        aliBalances.savingsShareValue += 1_000_000e6 - 1;
        aliBalances.claimableAssetsOf += 100_000e6 + 400_000e6 + 700_000e6 - 2;

        bobBalances.savingsShareValue += 200_000e6 - 1;
        bobBalances.claimableAssetsOf += 500_000e6 + 800_000e6 - 2;

        camBalances.savingsShareValue += 300_000e6 + 600_000e6 + 900_000e6 - 2;

        vaultBalances.savingsShareValue  = totalClaimable - 3;

        _assertVaultState();
        _assertAccountBalances(aliBalances);
        _assertAccountBalances(bobBalances);
        _assertAccountBalances(camBalances);
        _assertAccountBalances(vaultBalances);

        for (uint256 i = 0; i < 10; i++) {
            vm.expectRevert(IFTMS.InvalidRequestId.selector);
            spPrime.getPendingDepositCancellationRequest(i);
        }
    }

    function test_processPendingDepositCancellations_infiniteMaxAssets_limitedMaxRequests() external {
        _setupMockCallReverts();

        uint256 maxRequests = 6;

        vm.expectEmit(address(spPrime));
        emit IFTMS.ProcessPendingDepositCancellations(operator, type(uint256).max, maxRequests);

        // Deposit Request 0

        vm.expectEmit(address(spPrime));
        emit IFTMS.ClaimableAssetsIncreased(ali, spUSDC.convertToShares(100_000e6));

        vm.expectEmit(address(spPrime));
        emit IFTMS.DepositCancellation(0, ali, spUSDC.convertToShares(100_000e6));

        // Deposit Request 1

        vm.expectEmit(address(spPrime));
        emit IFTMS.DepositCancellation(1, bob, spUSDC.convertToShares(200_000e6));

        // Deposit Request 2

        vm.expectEmit(address(spPrime));
        emit IFTMS.DepositCancellation(2, cam, spUSDC.convertToShares(300_000e6));

        // Deposit Request 3

        vm.expectEmit(address(spPrime));
        emit IFTMS.ClaimableAssetsIncreased(ali, spUSDC.convertToShares(400_000e6));

        vm.expectEmit(address(spPrime));
        emit IFTMS.DepositCancellation(3, ali, spUSDC.convertToShares(400_000e6));

        // Deposit Request 4

        vm.expectEmit(address(spPrime));
        emit IFTMS.ClaimableAssetsIncreased(bob, spUSDC.convertToShares(500_000e6));

        vm.expectEmit(address(spPrime));
        emit IFTMS.DepositCancellation(4, bob, spUSDC.convertToShares(500_000e6));

        // Deposit Request 5

        vm.expectEmit(address(spPrime));
        emit IFTMS.DepositCancellation(5, cam, spUSDC.convertToShares(600_000e6));

        vm.prank(operator);
        spPrime.processPendingDepositCancellations(type(uint256).max, maxRequests);

        uint256 assetsWithdrawn = 100_000e6 + 200_000e6 + 300_000e6 + 400_000e6 + 500_000e6 + 600_000e6;
        uint256 totalClaimable  = 100_000e6 + 400_000e6 + 500_000e6;

        vaultState.totalClaimable        += totalClaimable - 2;
        vaultState.availableLiquidValue  -= assetsWithdrawn - 2;

        vaultState.depositCancellationRequests.pendingShareValue -= assetsWithdrawn - 2;
        vaultState.depositCancellationRequests.length            -= 6;
        vaultState.depositCancellationRequests.processedCount    += 6;

        aliBalances.claimableAssetsOf += 100_000e6 + 400_000e6 - 1;

        bobBalances.savingsShareValue += 200_000e6 - 1;
        bobBalances.claimableAssetsOf += 500_000e6 - 1;

        camBalances.savingsShareValue += 300_000e6 + 600_000e6 - 1;

        vaultBalances.savingsShareValue += totalClaimable - 1;
        vaultBalances.savingsShareValue -= assetsWithdrawn - 2;

        _assertVaultState();
        _assertAccountBalances(aliBalances);
        _assertAccountBalances(bobBalances);
        _assertAccountBalances(camBalances);
        _assertAccountBalances(vaultBalances);

        for (uint256 i = 0; i < 6; i++) {
            vm.expectRevert(IFTMS.InvalidRequestId.selector);
            spPrime.getPendingDepositCancellationRequest(i);
        }

        _assertDepositCancellationRequest(6, ali, 700_000e6 - 1);
        _assertDepositCancellationRequest(7, bob, 800_000e6 - 1);
        _assertDepositCancellationRequest(8, cam, 900_000e6 - 1);
        _assertDepositCancellationRequest(9, ali, 1_000_000e6 - 1);
    }

    function test_processPendingDepositCancellations_limitedMaxAssets_infiniteMaxRequests() external {
        _setupMockCallReverts();

        uint256 maxSavingsShares = spUSDC.convertToShares(2_000_000e6);

        vm.expectEmit(address(spPrime));
        emit IFTMS.ProcessPendingDepositCancellations(operator, maxSavingsShares, type(uint256).max);

        // Deposit Request 0

        vm.expectEmit(address(spPrime));
        emit IFTMS.ClaimableAssetsIncreased(ali, spUSDC.convertToShares(100_000e6));

        vm.expectEmit(address(spPrime));
        emit IFTMS.DepositCancellation(0, ali, spUSDC.convertToShares(100_000e6));

        // Deposit Request 1

        vm.expectEmit(address(spPrime));
        emit IFTMS.DepositCancellation(1, bob, spUSDC.convertToShares(200_000e6));

        // Deposit Request 2

        vm.expectEmit(address(spPrime));
        emit IFTMS.DepositCancellation(2, cam, spUSDC.convertToShares(300_000e6));

        // Deposit Request 3

        vm.expectEmit(address(spPrime));
        emit IFTMS.ClaimableAssetsIncreased(ali, spUSDC.convertToShares(400_000e6));

        vm.expectEmit(address(spPrime));
        emit IFTMS.DepositCancellation(3, ali, spUSDC.convertToShares(400_000e6));

        // Deposit Request 4

        vm.expectEmit(address(spPrime));
        emit IFTMS.ClaimableAssetsIncreased(bob, spUSDC.convertToShares(500_000e6));

        vm.expectEmit(address(spPrime));
        emit IFTMS.DepositCancellation(4, bob, spUSDC.convertToShares(500_000e6));

        // Deposit Request 5

        vm.expectEmit(address(spPrime));
        emit IFTMS.DepositCancellation(5, cam, spUSDC.convertToShares(500_000e6) + 2);  // Only 500k of the 600k is processed

        vm.prank(operator);
        spPrime.processPendingDepositCancellations(maxSavingsShares, type(uint256).max);

        uint256 assetsWithdrawn = 100_000e6 + 200_000e6 + 300_000e6 + 400_000e6 + 500_000e6 + 500_000e6;  // Only 500k of the last request is processed
        uint256 totalClaimable  = 100_000e6 + 400_000e6 + 500_000e6;

        vaultState.totalClaimable        += totalClaimable - 2;
        vaultState.availableLiquidValue  -= assetsWithdrawn;

        vaultState.depositCancellationRequests.pendingShareValue -= assetsWithdrawn;
        vaultState.depositCancellationRequests.length            -= 5;
        vaultState.depositCancellationRequests.processedCount    += 5;

        aliBalances.claimableAssetsOf += 100_000e6 + 400_000e6 - 1;

        bobBalances.savingsShareValue += 200_000e6 - 1;
        bobBalances.claimableAssetsOf += 500_000e6 - 1;

        camBalances.savingsShareValue += 300_000e6 + 500_000e6;

        vaultBalances.savingsShareValue += totalClaimable - 1;
        vaultBalances.savingsShareValue -= assetsWithdrawn;

        _assertVaultState();
        _assertAccountBalances(aliBalances);
        _assertAccountBalances(bobBalances);
        _assertAccountBalances(camBalances);
        _assertAccountBalances(vaultBalances);

        for (uint256 i = 0; i < 5; i++) {
            vm.expectRevert(IFTMS.InvalidRequestId.selector);
            spPrime.getPendingDepositCancellationRequest(i);
        }

        _assertDepositCancellationRequest(5, cam, 100_000e6 - 2);
        _assertDepositCancellationRequest(6, ali, 700_000e6 - 1);
        _assertDepositCancellationRequest(7, bob, 800_000e6 - 1);
        _assertDepositCancellationRequest(8, cam, 900_000e6 - 1);
        _assertDepositCancellationRequest(9, ali, 1_000_000e6 - 1);
    }

    function test_processPendingDepositCancellations_multipleCalls() external {
        _setupMockCallReverts();

        uint256 maxSavingsShares = spUSDC.convertToShares(2_000_000e6);

        vm.expectEmit(address(spPrime));
        emit IFTMS.ProcessPendingDepositCancellations(operator, maxSavingsShares, type(uint256).max);

        // Deposit Request 0

        vm.expectEmit(address(spPrime));
        emit IFTMS.ClaimableAssetsIncreased(ali, spUSDC.convertToShares(100_000e6));

        vm.expectEmit(address(spPrime));
        emit IFTMS.DepositCancellation(0, ali, spUSDC.convertToShares(100_000e6));

        // Deposit Request 1

        vm.expectEmit(address(spPrime));
        emit IFTMS.DepositCancellation(1, bob, spUSDC.convertToShares(200_000e6));

        // Deposit Request 2

        vm.expectEmit(address(spPrime));
        emit IFTMS.DepositCancellation(2, cam, spUSDC.convertToShares(300_000e6));

        // Deposit Request 3

        vm.expectEmit(address(spPrime));
        emit IFTMS.ClaimableAssetsIncreased(ali, spUSDC.convertToShares(400_000e6));

        vm.expectEmit(address(spPrime));
        emit IFTMS.DepositCancellation(3, ali, spUSDC.convertToShares(400_000e6));

        // Deposit Request 4

        vm.expectEmit(address(spPrime));
        emit IFTMS.ClaimableAssetsIncreased(bob, spUSDC.convertToShares(500_000e6));

        vm.expectEmit(address(spPrime));
        emit IFTMS.DepositCancellation(4, bob, spUSDC.convertToShares(500_000e6));

        // Deposit Request 5 (Partial)

        vm.expectEmit(address(spPrime));
        emit IFTMS.DepositCancellation(5, cam, spUSDC.convertToShares(500_000e6) + 2);  // Only 500k of the 600k is processed

        vm.prank(operator);
        spPrime.processPendingDepositCancellations(maxSavingsShares, type(uint256).max);

        uint256 assetsWithdrawn = 100_000e6 + 200_000e6 + 300_000e6 + 400_000e6 + 500_000e6 + 500_000e6;  // Only 500k of the last request is processed
        uint256 totalClaimable  = 100_000e6 + 400_000e6 + 500_000e6;

        vaultState.totalClaimable        += totalClaimable - 2;
        vaultState.availableLiquidValue  -= assetsWithdrawn;

        vaultState.depositCancellationRequests.pendingShareValue -= assetsWithdrawn;
        vaultState.depositCancellationRequests.length            -= 5;
        vaultState.depositCancellationRequests.processedCount    += 5;

        aliBalances.claimableAssetsOf += 100_000e6 + 400_000e6 - 1;

        bobBalances.savingsShareValue += 200_000e6 - 1;
        bobBalances.claimableAssetsOf += 500_000e6 - 1;

        camBalances.savingsShareValue += 300_000e6 + 500_000e6;

        vaultBalances.savingsShareValue += totalClaimable - 1;
        vaultBalances.savingsShareValue -= assetsWithdrawn;

        _assertVaultState();
        _assertAccountBalances(aliBalances);
        _assertAccountBalances(bobBalances);
        _assertAccountBalances(camBalances);
        _assertAccountBalances(vaultBalances);

        for (uint256 i = 0; i < 5; i++) {
            vm.expectRevert(IFTMS.InvalidRequestId.selector);
            spPrime.getPendingDepositCancellationRequest(i);
        }

        _assertDepositCancellationRequest(5, cam, 100_000e6 - 2);  // Partial fill
        _assertDepositCancellationRequest(6, ali, 700_000e6 - 1);
        _assertDepositCancellationRequest(7, bob, 800_000e6 - 1);
        _assertDepositCancellationRequest(8, cam, 900_000e6 - 1);
        _assertDepositCancellationRequest(9, ali, 1_000_000e6 - 1);

        vm.expectEmit(address(spPrime));
        emit IFTMS.ProcessPendingDepositCancellations(operator, type(uint256).max, type(uint256).max);

        // Deposit Request 5 (Remainder)

        vm.expectEmit(address(spPrime));
        emit IFTMS.DepositCancellation(5, cam, spUSDC.convertToShares(100_000e6) - 1);

        // Deposit Request 6

        vm.expectEmit(address(spPrime));
        emit IFTMS.ClaimableAssetsIncreased(ali, spUSDC.convertToShares(700_000e6));

        vm.expectEmit(address(spPrime));
        emit IFTMS.DepositCancellation(6, ali, spUSDC.convertToShares(700_000e6));

        // Deposit Request 7

        vm.expectEmit(address(spPrime));
        emit IFTMS.ClaimableAssetsIncreased(bob, spUSDC.convertToShares(800_000e6));

        vm.expectEmit(address(spPrime));
        emit IFTMS.DepositCancellation(7, bob, spUSDC.convertToShares(800_000e6));

        // Deposit Request 8

        vm.expectEmit(address(spPrime));
        emit IFTMS.DepositCancellation(8, cam, spUSDC.convertToShares(900_000e6));

        // Deposit Request 9

        vm.expectEmit(address(spPrime));
        emit IFTMS.DepositCancellation(9, ali, spUSDC.convertToShares(1_000_000e6));

        vm.prank(operator);
        spPrime.processPendingDepositCancellations(type(uint256).max, type(uint256).max);

        totalClaimable = 700_000e6 + 800_000e6;

        vaultState.totalClaimable        += totalClaimable - 1;
        vaultState.availableLiquidValue   = 0;

        vaultState.depositCancellationRequests.pendingShareValue  = 0;
        vaultState.depositCancellationRequests.length            -= 5;
        vaultState.depositCancellationRequests.processedCount    += 5;

        aliBalances.savingsShareValue += 1_000_000e6 - 1;
        aliBalances.claimableAssetsOf += 700_000e6 - 1;

        bobBalances.claimableAssetsOf += 800_000e6 - 1;

        camBalances.savingsShareValue += 100_000e6 + 900_000e6 - 2;

        vaultBalances.savingsShareValue  = vaultState.totalClaimable;

        _assertVaultState();
        _assertAccountBalances(aliBalances);
        _assertAccountBalances(bobBalances);
        _assertAccountBalances(camBalances);
        _assertAccountBalances(vaultBalances);

        for (uint256 i = 0; i < 10; i++) {
            vm.expectRevert(IFTMS.InvalidRequestId.selector);
            spPrime.getPendingDepositCancellationRequest(i);
        }
    }

    function _getMaxCancellableAmount(uint256 requestAmount, uint256 maxSavingsShares, uint256 savingsSharesWithdrawn)
        internal view returns (uint256 savingsShares, uint256 assets, bool isPartial)
    {
        uint256 requestShares = spUSDC.convertToShares(requestAmount);

        savingsShares = savingsSharesWithdrawn + requestShares > maxSavingsShares
            ? maxSavingsShares - savingsSharesWithdrawn
            : requestShares;

        assets    = spUSDC.convertToAssets(savingsShares);
        isPartial = savingsShares < requestShares;
    }

    function _mockTransferRevert(uint256 savingsShares, address owner) internal {
        vm.mockCallRevert(
            address(spUSDC),
            abi.encodeWithSelector(IERC20.transfer.selector, owner, savingsShares),
            ""
        );
    }

    function _assumeUniqueAmount(address owner, uint256 savingsShares) internal {
        vm.assume(!amountToBeProcessed[owner][savingsShares]);

        amountToBeProcessed[owner][savingsShares] = true;
    }

    function testFuzz_processPendingDepositCancellations(uint256 maxSavingsShareValue, uint256 maxRequests) external {
        maxSavingsShareValue = _bound(maxSavingsShareValue, 0, 2 * vaultState.depositCancellationRequests.pendingShareValue);
        maxRequests          = _bound(maxRequests,          0, 2 * vaultState.depositCancellationRequests.length);

        uint256 maxSavingsShares = spUSDC.convertToShares(maxSavingsShareValue);

        uint256 savingsSharesWithdrawn;
        uint256 totalClaimable;

        for (uint256 i = 0; i < maxRequests; ++i) {
            if (i == 0) {
                ( uint256 savingsShares, uint256 assets, bool isPartial ) = _getMaxCancellableAmount(100_000e6, maxSavingsShares, savingsSharesWithdrawn);

                _assumeUniqueAmount(ali, savingsShares);
                _mockTransferRevert(savingsShares, ali);

                aliBalances.claimableAssetsOf += assets;
                totalClaimable                += assets;
                savingsSharesWithdrawn        += savingsShares;

                if (isPartial) break;
            }

            if (i == 1) {
                ( uint256 savingsShares, uint256 assets, bool isPartial ) = _getMaxCancellableAmount(200_000e6, maxSavingsShares, savingsSharesWithdrawn);

                _assumeUniqueAmount(bob, savingsShares);

                bobBalances.savingsShareValue += assets;
                savingsSharesWithdrawn += savingsShares;

                if (isPartial) break;
            }

            if (i == 2) {
                ( uint256 savingsShares, uint256 assets, bool isPartial ) = _getMaxCancellableAmount(300_000e6, maxSavingsShares, savingsSharesWithdrawn);

                _assumeUniqueAmount(cam, savingsShares);

                camBalances.savingsShareValue += assets;
                savingsSharesWithdrawn += savingsShares;

                if (isPartial) break;
            }

            if (i == 3) {
                ( uint256 savingsShares, uint256 assets, bool isPartial ) = _getMaxCancellableAmount(400_000e6, maxSavingsShares, savingsSharesWithdrawn);

                _assumeUniqueAmount(ali, savingsShares);
                _mockTransferRevert(savingsShares, ali);

                aliBalances.claimableAssetsOf += assets;
                totalClaimable                += assets;
                savingsSharesWithdrawn        += savingsShares;

                if (isPartial) break;
            }

            if (i == 4) {
                ( uint256 savingsShares, uint256 assets, bool isPartial ) = _getMaxCancellableAmount(500_000e6, maxSavingsShares, savingsSharesWithdrawn);

                _assumeUniqueAmount(bob, savingsShares);
                _mockTransferRevert(savingsShares, bob);

                bobBalances.claimableAssetsOf += assets;
                totalClaimable                += assets;
                savingsSharesWithdrawn        += savingsShares;

                if (isPartial) break;
            }

            if (i == 5) {
                ( uint256 savingsShares, uint256 assets, bool isPartial ) = _getMaxCancellableAmount(600_000e6, maxSavingsShares, savingsSharesWithdrawn);

                _assumeUniqueAmount(cam, savingsShares);

                camBalances.savingsShareValue += assets;
                savingsSharesWithdrawn += savingsShares;

                if (isPartial) break;
            }

            if (i == 6) {
                ( uint256 savingsShares, uint256 assets, bool isPartial ) = _getMaxCancellableAmount(700_000e6, maxSavingsShares, savingsSharesWithdrawn);

                _assumeUniqueAmount(ali, savingsShares);
                _mockTransferRevert(savingsShares, ali);

                aliBalances.claimableAssetsOf += assets;
                totalClaimable                += assets;
                savingsSharesWithdrawn        += savingsShares;

                if (isPartial) break;
            }

            if (i == 7) {
                ( uint256 savingsShares, uint256 assets, bool isPartial ) = _getMaxCancellableAmount(800_000e6, maxSavingsShares, savingsSharesWithdrawn);

                _assumeUniqueAmount(bob, savingsShares);
                _mockTransferRevert(savingsShares, bob);

                bobBalances.claimableAssetsOf += assets;
                totalClaimable                += assets;
                savingsSharesWithdrawn        += savingsShares;

                if (isPartial) break;
            }

            if (i == 8) {
                ( uint256 savingsShares, uint256 assets, bool isPartial ) = _getMaxCancellableAmount(900_000e6, maxSavingsShares, savingsSharesWithdrawn);

                _assumeUniqueAmount(cam, savingsShares);

                camBalances.savingsShareValue += assets;
                savingsSharesWithdrawn += savingsShares;

                if (isPartial) break;
            }

            if (i == 9) {
                ( uint256 savingsShares, uint256 assets, bool isPartial ) = _getMaxCancellableAmount(1_000_000e6, maxSavingsShares, savingsSharesWithdrawn);

                _assumeUniqueAmount(ali, savingsShares);

                aliBalances.savingsShareValue += assets;
                savingsSharesWithdrawn += savingsShares;

                if (isPartial) break;
            }

            --vaultState.depositCancellationRequests.length;
            ++vaultState.depositCancellationRequests.processedCount;

            if (vaultState.depositCancellationRequests.length == 0) break;
        }

        uint256 assetsWithdrawn = spUSDC.convertToAssets(savingsSharesWithdrawn);

        vaultState.totalClaimable                                += totalClaimable;
        vaultState.availableLiquidValue                          -= assetsWithdrawn;
        vaultState.depositCancellationRequests.pendingShareValue -= assetsWithdrawn;

        vaultBalances.savingsShareValue += totalClaimable;
        vaultBalances.savingsShareValue -= assetsWithdrawn;

        vm.prank(operator);
        spPrime.processPendingDepositCancellations(maxSavingsShares, maxRequests);

        _assertVaultState(10);
        _assertAccountBalances(aliBalances,   10);
        _assertAccountBalances(bobBalances,   10);
        _assertAccountBalances(camBalances,   10);
        _assertAccountBalances(vaultBalances, 10);
    }

}

contract ProcessPendingRedeemsTests is ProcessPendingTests {

    address internal ali = makeAddr("ali");
    address internal bob = makeAddr("bob");
    address internal cam = makeAddr("cam");

    AccountBalances internal aliBalances;
    AccountBalances internal bobBalances;
    AccountBalances internal camBalances;
    AccountBalances internal vaultBalances;

    mapping(address => mapping(uint256 => bool)) internal amountToBeProcessed;

    function setUp() public override {
        super.setUp();

        vm.label(ali, "ali");
        vm.label(bob, "bob");
        vm.label(cam, "cam");

        _setAccountStatus(ali, IFTMS.AccountStatus.REGISTERED);
        _setAccountStatus(bob, IFTMS.AccountStatus.REGISTERED);
        _setAccountStatus(cam, IFTMS.AccountStatus.REGISTERED);

        // All deposits will be filled

        _requestDeposit(ali, 100_000e6 + 400_000e6 + 700_000e6 + 1_000_000e6);
        _requestDeposit(bob, 200_000e6 + 500_000e6 + 800_000e6);
        _requestDeposit(cam, 300_000e6 + 600_000e6 + 900_000e6);

        _processPendingDeposits();

        _requestRedeem(ali, spPrime.convertReferenceValueToShares(100_000e6));  // Will fail
        _requestRedeem(bob, spPrime.convertReferenceValueToShares(200_000e6));
        _requestRedeem(cam, spPrime.convertReferenceValueToShares(300_000e6));
        _requestRedeem(ali, spPrime.convertReferenceValueToShares(400_000e6));  // Will fail
        _requestRedeem(bob, spPrime.convertReferenceValueToShares(500_000e6));  // Will fail
        _requestRedeem(cam, spPrime.convertReferenceValueToShares(600_000e6));
        _requestRedeem(ali, spPrime.convertReferenceValueToShares(700_000e6));  // Will fail
        _requestRedeem(bob, spPrime.convertReferenceValueToShares(800_000e6));  // Will fail
        _requestRedeem(cam, spPrime.convertReferenceValueToShares(900_000e6));
        _requestRedeem(ali, spPrime.convertReferenceValueToShares(1_000_000e6));

        uint256 depositedAssets = 5_500_000e6;

        _take(spUSDC.convertToShares(800_000e6));  // 800k so the last redeem cannot be fully fulfilled

        vaultState.rho                     = vm.getBlockTimestamp();
        vaultState.chi                     = 1.049999999999999999961070145e27;
        vaultState.totalValue             += depositedAssets - 5;
        vaultState.availableCapacityValue -= depositedAssets - 5;
        vaultState.availableLiquidValue   += depositedAssets - 800_000e6 - 2;

        vaultState.depositRequests.processedCount += 3;

        vaultState.redeemRequests.pendingShareValue += depositedAssets - 6;
        vaultState.redeemRequests.length            += 10;

        aliBalances = AccountBalances({
            account           : ali,
            assets            : 0,
            shareValue        : 1,
            savingsShareValue : 0,
            claimableAssetsOf : 0
        });

        bobBalances = AccountBalances({
            account           : bob,
            assets            : 0,
            shareValue        : 0,
            savingsShareValue : 0,
            claimableAssetsOf : 0
        });

        camBalances = AccountBalances({
            account           : cam,
            assets            : 0,
            shareValue        : 0,
            savingsShareValue : 0,
            claimableAssetsOf : 0
        });

        vaultBalances = AccountBalances({
            account           : address(spPrime),
            assets            : 0,
            shareValue        : depositedAssets - 6,
            savingsShareValue : depositedAssets - 800_000e6 - 2,
            claimableAssetsOf : 0
        });

        _assertVaultState();

        _assertAccountBalances(aliBalances);
        _assertAccountBalances(bobBalances);
        _assertAccountBalances(camBalances);
        _assertAccountBalances(vaultBalances);

        for (uint256 i = 0; i < 3; i++) {
            vm.expectRevert(IFTMS.InvalidRequestId.selector);
            spPrime.getPendingDepositRequest(i);
        }

        _assertRedeemRequest(0, ali, 100_000e6 - 1);
        _assertRedeemRequest(1, bob, 200_000e6 - 1);
        _assertRedeemRequest(2, cam, 300_000e6 - 1);
        _assertRedeemRequest(3, ali, 400_000e6 - 1);
        _assertRedeemRequest(4, bob, 500_000e6 - 1);
        _assertRedeemRequest(5, cam, 600_000e6 - 1);
        _assertRedeemRequest(6, ali, 700_000e6 - 1);
        _assertRedeemRequest(7, bob, 800_000e6 - 1);
        _assertRedeemRequest(8, cam, 900_000e6 - 1);
        _assertRedeemRequest(9, ali, 1_000_000e6 - 2);
    }

    function _setupMockCallReverts() internal {
        vm.mockCallRevert(
            address(spUSDC),
            abi.encodeWithSelector(IERC20.transfer.selector, ali, spUSDC.convertToShares(100_000e6) - 1),
            ""
        );

        vm.mockCallRevert(
            address(spUSDC),
            abi.encodeWithSelector(IERC20.transfer.selector, ali, spUSDC.convertToShares(400_000e6) - 1),
            ""
        );

        vm.mockCallRevert(
            address(spUSDC),
            abi.encodeWithSelector(IERC20.transfer.selector, bob, spUSDC.convertToShares(500_000e6) - 1),
            ""
        );

        vm.mockCallRevert(
            address(spUSDC),
            abi.encodeWithSelector(IERC20.transfer.selector, ali, spUSDC.convertToShares(700_000e6) - 1),
            ""
        );

        vm.mockCallRevert(
            address(spUSDC),
            abi.encodeWithSelector(IERC20.transfer.selector, bob, spUSDC.convertToShares(800_000e6) - 1),
            ""
        );
    }

    // Failure tests

    function test_processPendingRedeems_isPaused() external {
        _pause();

        vm.expectRevert(IFTMS.IsPaused.selector);
        vm.prank(operator);
        spPrime.processPendingRedeems(type(uint256).max, type(uint256).max);
    }

    // Success tests

    function test_processPendingRedeems_skipsDirectTransferForUnregisteredOwner() external {
        // Set ali to NONE and bob to FROZEN without any mockCallRevert:
        // _sendAssets must skip the direct transfer to the owner and credit claimableAssetsOf.
        _setAccountStatus(ali, IFTMS.AccountStatus.NONE);
        _setAccountStatus(bob, IFTMS.AccountStatus.FROZEN);

        vm.expectEmit(address(spPrime));
        emit IFTMS.ClaimableAssetsIncreased(ali, spUSDC.convertToShares(100_000e6) - 1);

        vm.expectEmit(address(spPrime));
        emit IFTMS.Redeem(0, ali, spPrime.convertReferenceValueToShares(100_000e6), spUSDC.convertToShares(100_000e6) - 1);

        vm.expectEmit(address(spPrime));
        emit IFTMS.ClaimableAssetsIncreased(bob, spUSDC.convertToShares(200_000e6) - 1);

        vm.expectEmit(address(spPrime));
        emit IFTMS.Redeem(1, bob, spPrime.convertReferenceValueToShares(200_000e6), spUSDC.convertToShares(200_000e6) - 1);

        _processPendingRedeems(2);

        vaultState.totalValue             -= 100_000e6 + 200_000e6;
        vaultState.totalClaimable         += 100_000e6 + 200_000e6 - 3;
        vaultState.availableCapacityValue += 100_000e6 + 200_000e6;
        vaultState.availableLiquidValue   -= 100_000e6 + 200_000e6 - 3;

        vaultState.redeemRequests.pendingShareValue -= 100_000e6 + 200_000e6;
        vaultState.redeemRequests.length            -= 2;
        vaultState.redeemRequests.processedCount    += 2;

        aliBalances.claimableAssetsOf += 100_000e6 - 2;

        bobBalances.claimableAssetsOf += 200_000e6 - 2;

        vaultBalances.shareValue -= 100_000e6 + 200_000e6;

        _assertVaultState();

        _assertAccountBalances(aliBalances);
        _assertAccountBalances(bobBalances);
        _assertAccountBalances(camBalances);
        _assertAccountBalances(vaultBalances);

        vm.expectRevert(IFTMS.InvalidRequestId.selector);
        spPrime.getPendingRedeemRequest(0);

        vm.expectRevert(IFTMS.InvalidRequestId.selector);
        spPrime.getPendingRedeemRequest(1);
    }

    function test_processPendingRedeems_infiniteMaxShares_infiniteMaxRequests() external {
        _setupMockCallReverts();

        vm.expectEmit(address(spPrime));
        emit IFTMS.ProcessPendingRedeems(operator, type(uint256).max, type(uint256).max);

        // Redeem Request 0

        vm.expectEmit(address(spPrime));
        emit IERC20.Transfer(address(spPrime), address(0), spPrime.convertReferenceValueToShares(100_000e6));

        vm.expectEmit(address(spPrime));
        emit IFTMS.ClaimableAssetsIncreased(ali, spUSDC.convertToShares(100_000e6) - 1);

        vm.expectEmit(address(spPrime));
        emit IFTMS.Redeem(0, ali, spPrime.convertReferenceValueToShares(100_000e6), spUSDC.convertToShares(100_000e6) - 1);

        // Redeem Request 1

        vm.expectEmit(address(spPrime));
        emit IERC20.Transfer(address(spPrime), address(0), spPrime.convertReferenceValueToShares(200_000e6));

        vm.expectEmit(address(spPrime));
        emit IFTMS.Redeem(1, bob, spPrime.convertReferenceValueToShares(200_000e6), spUSDC.convertToShares(200_000e6) - 1);

        // Redeem Request 2

        vm.expectEmit(address(spPrime));
        emit IERC20.Transfer(address(spPrime), address(0), spPrime.convertReferenceValueToShares(300_000e6));

        vm.expectEmit(address(spPrime));
        emit IFTMS.Redeem(2, cam, spPrime.convertReferenceValueToShares(300_000e6), spUSDC.convertToShares(300_000e6) - 1);

        // Redeem Request 3

        vm.expectEmit(address(spPrime));
        emit IERC20.Transfer(address(spPrime), address(0), spPrime.convertReferenceValueToShares(400_000e6));

        vm.expectEmit(address(spPrime));
        emit IFTMS.ClaimableAssetsIncreased(ali, spUSDC.convertToShares(400_000e6) - 1);

        vm.expectEmit(address(spPrime));
        emit IFTMS.Redeem(3, ali, spPrime.convertReferenceValueToShares(400_000e6), spUSDC.convertToShares(400_000e6) - 1);

        // Redeem Request 4

        vm.expectEmit(address(spPrime));
        emit IERC20.Transfer(address(spPrime), address(0), spPrime.convertReferenceValueToShares(500_000e6));

        vm.expectEmit(address(spPrime));
        emit IFTMS.ClaimableAssetsIncreased(bob, spUSDC.convertToShares(500_000e6) - 1);

        vm.expectEmit(address(spPrime));
        emit IFTMS.Redeem(4, bob, spPrime.convertReferenceValueToShares(500_000e6), spUSDC.convertToShares(500_000e6) - 1);

        // Redeem Request 5

        vm.expectEmit(address(spPrime));
        emit IERC20.Transfer(address(spPrime), address(0), spPrime.convertReferenceValueToShares(600_000e6));

        vm.expectEmit(address(spPrime));
        emit IFTMS.Redeem(5, cam, spPrime.convertReferenceValueToShares(600_000e6), spUSDC.convertToShares(600_000e6) - 1);

        // Redeem Request 6

        vm.expectEmit(address(spPrime));
        emit IERC20.Transfer(address(spPrime), address(0), spPrime.convertReferenceValueToShares(700_000e6));

        vm.expectEmit(address(spPrime));
        emit IFTMS.ClaimableAssetsIncreased(ali, spUSDC.convertToShares(700_000e6) - 1);

        vm.expectEmit(address(spPrime));
        emit IFTMS.Redeem(6, ali, spPrime.convertReferenceValueToShares(700_000e6), spUSDC.convertToShares(700_000e6) - 1);

        // Redeem Request 7

        vm.expectEmit(address(spPrime));
        emit IERC20.Transfer(address(spPrime), address(0), spPrime.convertReferenceValueToShares(800_000e6));

        vm.expectEmit(address(spPrime));
        emit IFTMS.ClaimableAssetsIncreased(bob, spUSDC.convertToShares(800_000e6) - 1);

        vm.expectEmit(address(spPrime));
        emit IFTMS.Redeem(7, bob, spPrime.convertReferenceValueToShares(800_000e6), spUSDC.convertToShares(800_000e6) - 1);

        // Redeem Request 8

        vm.expectEmit(address(spPrime));
        emit IERC20.Transfer(address(spPrime), address(0), spPrime.convertReferenceValueToShares(900_000e6));

        vm.expectEmit(address(spPrime));
        emit IFTMS.Redeem(8, cam, spPrime.convertReferenceValueToShares(900_000e6), spUSDC.convertToShares(900_000e6) - 1);

        // Redeem Request 9

        vm.expectEmit(address(spPrime));
        emit IERC20.Transfer(address(spPrime), address(0), spPrime.convertReferenceValueToShares(200_000e6) + 11);  // Only ~200k of the last 1MM deposit

        vm.expectEmit(address(spPrime));
        emit IFTMS.Redeem(9, ali, spPrime.convertReferenceValueToShares(200_000e6) + 11, spUSDC.convertToShares(200_000e6) + 10);

        vm.prank(operator);
        spPrime.processPendingRedeems(type(uint256).max, type(uint256).max);

        uint256 assetsRedeemed = 5_500_000e6 - 800_000e6;
        uint256 totalClaimable = 100_000e6 + 400_000e6 + 500_000e6 + 700_000e6 + 800_000e6;

        vaultState.totalValue              = 800_000e6 - 12;
        vaultState.totalClaimable         += totalClaimable - 9;
        vaultState.availableCapacityValue += assetsRedeemed + 7;
        vaultState.availableLiquidValue    = 2;

        vaultState.redeemRequests.pendingShareValue -= assetsRedeemed + 7;
        vaultState.redeemRequests.length            -= 9;
        vaultState.redeemRequests.processedCount    += 9;

        aliBalances.savingsShareValue += 200_000e6 + 10;
        aliBalances.claimableAssetsOf += 100_000e6 + 400_000e6 + 700_000e6 - 5;

        bobBalances.savingsShareValue += 200_000e6 - 2;
        bobBalances.claimableAssetsOf += 500_000e6 + 800_000e6 - 4;

        camBalances.savingsShareValue += 300_000e6 + 600_000e6 + 900_000e6 - 6;

        vaultBalances.shareValue        -= assetsRedeemed + 7;
        vaultBalances.savingsShareValue  = vaultState.totalClaimable + 3;

        _assertVaultState();
        _assertAccountBalances(aliBalances);
        _assertAccountBalances(bobBalances);
        _assertAccountBalances(camBalances);
        _assertAccountBalances(vaultBalances);

        for (uint256 i = 0; i < 9; i++) {
            vm.expectRevert(IFTMS.InvalidRequestId.selector);
            spPrime.getPendingRedeemRequest(i);
        }

        _assertRedeemRequest(9, ali, 800_000e6 - 13);  // Partial fill
    }

    function test_processPendingRedeems_infiniteMaxShares_limitedMaxRequests() external {
        _setupMockCallReverts();

        uint256 maxRequests = 6;

        vm.expectEmit(address(spPrime));
        emit IFTMS.ProcessPendingRedeems(operator, type(uint256).max, maxRequests);

        // Redeem Request 0

        vm.expectEmit(address(spPrime));
        emit IERC20.Transfer(address(spPrime), address(0), spPrime.convertReferenceValueToShares(100_000e6));

        vm.expectEmit(address(spPrime));
        emit IFTMS.ClaimableAssetsIncreased(ali, spUSDC.convertToShares(100_000e6) - 1);

        vm.expectEmit(address(spPrime));
        emit IFTMS.Redeem(0, ali, spPrime.convertReferenceValueToShares(100_000e6), spUSDC.convertToShares(100_000e6) - 1);

        // Redeem Request 1

        vm.expectEmit(address(spPrime));
        emit IERC20.Transfer(address(spPrime), address(0), spPrime.convertReferenceValueToShares(200_000e6));

        vm.expectEmit(address(spPrime));
        emit IFTMS.Redeem(1, bob, spPrime.convertReferenceValueToShares(200_000e6), spUSDC.convertToShares(200_000e6) - 1);

        // Redeem Request 2

        vm.expectEmit(address(spPrime));
        emit IERC20.Transfer(address(spPrime), address(0), spPrime.convertReferenceValueToShares(300_000e6));

        vm.expectEmit(address(spPrime));
        emit IFTMS.Redeem(2, cam, spPrime.convertReferenceValueToShares(300_000e6), spUSDC.convertToShares(300_000e6) - 1);

        // Redeem Request 3

        vm.expectEmit(address(spPrime));
        emit IERC20.Transfer(address(spPrime), address(0), spPrime.convertReferenceValueToShares(400_000e6));

        vm.expectEmit(address(spPrime));
        emit IFTMS.ClaimableAssetsIncreased(ali, spUSDC.convertToShares(400_000e6) - 1);

        vm.expectEmit(address(spPrime));
        emit IFTMS.Redeem(3, ali, spPrime.convertReferenceValueToShares(400_000e6), spUSDC.convertToShares(400_000e6) - 1);

        // Redeem Request 4

        vm.expectEmit(address(spPrime));
        emit IERC20.Transfer(address(spPrime), address(0), spPrime.convertReferenceValueToShares(500_000e6));

        vm.expectEmit(address(spPrime));
        emit IFTMS.ClaimableAssetsIncreased(bob, spUSDC.convertToShares(500_000e6) - 1);

        vm.expectEmit(address(spPrime));
        emit IFTMS.Redeem(4, bob, spPrime.convertReferenceValueToShares(500_000e6), spUSDC.convertToShares(500_000e6) - 1);

        // Redeem Request 5

        vm.expectEmit(address(spPrime));
        emit IERC20.Transfer(address(spPrime), address(0), spPrime.convertReferenceValueToShares(600_000e6));

        vm.expectEmit(address(spPrime));
        emit IFTMS.Redeem(5, cam, spPrime.convertReferenceValueToShares(600_000e6), spUSDC.convertToShares(600_000e6) - 1);

        vm.prank(operator);
        spPrime.processPendingRedeems(type(uint256).max, maxRequests);

        uint256 assetsRedeemed = 100_000e6 + 200_000e6 + 300_000e6 + 400_000e6 + 500_000e6 + 600_000e6;
        uint256 totalClaimable = 100_000e6 + 400_000e6 + 500_000e6;

        vaultState.totalValue             -= assetsRedeemed - 2;
        vaultState.totalClaimable         += totalClaimable - 5;
        vaultState.availableCapacityValue += assetsRedeemed - 2;
        vaultState.availableLiquidValue   -= assetsRedeemed - 9;

        vaultState.redeemRequests.pendingShareValue -= assetsRedeemed - 2;
        vaultState.redeemRequests.length            -= 6;
        vaultState.redeemRequests.processedCount    += 6;

        aliBalances.claimableAssetsOf += 100_000e6 + 400_000e6 - 3;

        bobBalances.savingsShareValue += 200_000e6 - 2;
        bobBalances.claimableAssetsOf += 500_000e6 - 2;

        camBalances.savingsShareValue += 300_000e6 + 600_000e6 - 4;

        vaultBalances.shareValue        -= assetsRedeemed - 2;
        vaultBalances.savingsShareValue += totalClaimable - 5;
        vaultBalances.savingsShareValue -= assetsRedeemed - 9;

        _assertVaultState();
        _assertAccountBalances(aliBalances);
        _assertAccountBalances(bobBalances);
        _assertAccountBalances(camBalances);
        _assertAccountBalances(vaultBalances);

        for (uint256 i = 0; i < 6; i++) {
            vm.expectRevert(IFTMS.InvalidRequestId.selector);
            spPrime.getPendingRedeemRequest(i);
        }

        _assertRedeemRequest(6, ali, 700_000e6 - 1);
        _assertRedeemRequest(7, bob, 800_000e6 - 1);
        _assertRedeemRequest(8, cam, 900_000e6 - 1);
        _assertRedeemRequest(9, ali, 1_000_000e6 - 2);
    }

    function test_processPendingRedeems_limitedMaxShares_infiniteMaxRequests() external {
        _setupMockCallReverts();

        uint256 maxShares = spPrime.convertReferenceValueToShares(2_000_000e6);

        vm.expectEmit(address(spPrime));
        emit IFTMS.ProcessPendingRedeems(operator, maxShares, type(uint256).max);

        // Redeem Request 0

        vm.expectEmit(address(spPrime));
        emit IERC20.Transfer(address(spPrime), address(0), spPrime.convertReferenceValueToShares(100_000e6));

        vm.expectEmit(address(spPrime));
        emit IFTMS.ClaimableAssetsIncreased(ali, spUSDC.convertToShares(100_000e6) - 1);

        vm.expectEmit(address(spPrime));
        emit IFTMS.Redeem(0, ali, spPrime.convertReferenceValueToShares(100_000e6), spUSDC.convertToShares(100_000e6) - 1);

        // Redeem Request 1

        vm.expectEmit(address(spPrime));
        emit IERC20.Transfer(address(spPrime), address(0), spPrime.convertReferenceValueToShares(200_000e6));

        vm.expectEmit(address(spPrime));
        emit IFTMS.Redeem(1, bob, spPrime.convertReferenceValueToShares(200_000e6), spUSDC.convertToShares(200_000e6) - 1);

        // Redeem Request 2

        vm.expectEmit(address(spPrime));
        emit IERC20.Transfer(address(spPrime), address(0), spPrime.convertReferenceValueToShares(300_000e6));

        vm.expectEmit(address(spPrime));
        emit IFTMS.Redeem(2, cam, spPrime.convertReferenceValueToShares(300_000e6), spUSDC.convertToShares(300_000e6) - 1);

        // Redeem Request 3

        vm.expectEmit(address(spPrime));
        emit IERC20.Transfer(address(spPrime), address(0), spPrime.convertReferenceValueToShares(400_000e6));

        vm.expectEmit(address(spPrime));
        emit IFTMS.ClaimableAssetsIncreased(ali, spUSDC.convertToShares(400_000e6) - 1);

        vm.expectEmit(address(spPrime));
        emit IFTMS.Redeem(3, ali, spPrime.convertReferenceValueToShares(400_000e6), spUSDC.convertToShares(400_000e6) - 1);

        // Redeem Request 4

        vm.expectEmit(address(spPrime));
        emit IERC20.Transfer(address(spPrime), address(0), spPrime.convertReferenceValueToShares(500_000e6));

        vm.expectEmit(address(spPrime));
        emit IFTMS.ClaimableAssetsIncreased(bob, spUSDC.convertToShares(500_000e6) - 1);

        vm.expectEmit(address(spPrime));
        emit IFTMS.Redeem(4, bob, spPrime.convertReferenceValueToShares(500_000e6), spUSDC.convertToShares(500_000e6) - 1);

        // Redeem Request 5

        vm.expectEmit(address(spPrime));
        emit IERC20.Transfer(address(spPrime), address(0), spPrime.convertReferenceValueToShares(500_000e6) + 1);

        vm.expectEmit(address(spPrime));
        emit IFTMS.Redeem(5, cam, spPrime.convertReferenceValueToShares(500_000e6) + 1, spUSDC.convertToShares(500_000e6));

        vm.prank(operator);
        spPrime.processPendingRedeems(maxShares, type(uint256).max);

        uint256 assetsRedeemed = 2_000_000e6;
        uint256 totalClaimable = 100_000e6 + 400_000e6 + 500_000e6;

        vaultState.totalValue             -= assetsRedeemed - 1;
        vaultState.totalClaimable         += totalClaimable - 5;
        vaultState.availableCapacityValue += assetsRedeemed - 1;
        vaultState.availableLiquidValue   -= assetsRedeemed - 8;

        vaultState.redeemRequests.pendingShareValue -= assetsRedeemed - 1;
        vaultState.redeemRequests.length            -= 5;
        vaultState.redeemRequests.processedCount    += 5;

        aliBalances.claimableAssetsOf += 100_000e6 + 400_000e6 - 3;

        bobBalances.savingsShareValue += 200_000e6 - 2;
        bobBalances.claimableAssetsOf += 500_000e6 - 2;

        camBalances.savingsShareValue += 300_000e6 + 500_000e6 - 3;

        vaultBalances.shareValue        -= assetsRedeemed - 1;
        vaultBalances.savingsShareValue += totalClaimable - 4;
        vaultBalances.savingsShareValue -= assetsRedeemed - 8;

        _assertVaultState();
        _assertAccountBalances(aliBalances);
        _assertAccountBalances(bobBalances);
        _assertAccountBalances(camBalances);
        _assertAccountBalances(vaultBalances);

        for (uint256 i = 0; i < 5; i++) {
            vm.expectRevert(IFTMS.InvalidRequestId.selector);
            spPrime.getPendingRedeemRequest(i);
        }

        _assertRedeemRequest(5, cam, 100_000e6 - 2);  // 500k out of 600k redeemed
        _assertRedeemRequest(6, ali, 700_000e6 - 1);
        _assertRedeemRequest(7, bob, 800_000e6 - 1);
        _assertRedeemRequest(8, cam, 900_000e6 - 1);
        _assertRedeemRequest(9, ali, 1_000_000e6 - 2);
    }

    function test_processPendingRedeems_multipleCalls() external {
        _setupMockCallReverts();

        uint256 maxShares = spPrime.convertReferenceValueToShares(2_000_000e6);

        vm.expectEmit(address(spPrime));
        emit IFTMS.ProcessPendingRedeems(operator, maxShares, type(uint256).max);

        // Redeem Request 0

        vm.expectEmit(address(spPrime));
        emit IERC20.Transfer(address(spPrime), address(0), spPrime.convertReferenceValueToShares(100_000e6));

        vm.expectEmit(address(spPrime));
        emit IFTMS.ClaimableAssetsIncreased(ali, spUSDC.convertToShares(100_000e6) - 1);

        vm.expectEmit(address(spPrime));
        emit IFTMS.Redeem(0, ali, spPrime.convertReferenceValueToShares(100_000e6), spUSDC.convertToShares(100_000e6) - 1);

        // Redeem Request 1

        vm.expectEmit(address(spPrime));
        emit IERC20.Transfer(address(spPrime), address(0), spPrime.convertReferenceValueToShares(200_000e6));

        vm.expectEmit(address(spPrime));
        emit IFTMS.Redeem(1, bob, spPrime.convertReferenceValueToShares(200_000e6), spUSDC.convertToShares(200_000e6) - 1);

        // Redeem Request 2

        vm.expectEmit(address(spPrime));
        emit IERC20.Transfer(address(spPrime), address(0), spPrime.convertReferenceValueToShares(300_000e6));

        vm.expectEmit(address(spPrime));
        emit IFTMS.Redeem(2, cam, spPrime.convertReferenceValueToShares(300_000e6), spUSDC.convertToShares(300_000e6) - 1);

        // Redeem Request 3

        vm.expectEmit(address(spPrime));
        emit IERC20.Transfer(address(spPrime), address(0), spPrime.convertReferenceValueToShares(400_000e6));

        vm.expectEmit(address(spPrime));
        emit IFTMS.ClaimableAssetsIncreased(ali, spUSDC.convertToShares(400_000e6) - 1);

        vm.expectEmit(address(spPrime));
        emit IFTMS.Redeem(3, ali, spPrime.convertReferenceValueToShares(400_000e6), spUSDC.convertToShares(400_000e6) - 1);

        // Redeem Request 4

        vm.expectEmit(address(spPrime));
        emit IERC20.Transfer(address(spPrime), address(0), spPrime.convertReferenceValueToShares(500_000e6));

        vm.expectEmit(address(spPrime));
        emit IFTMS.ClaimableAssetsIncreased(bob, spUSDC.convertToShares(500_000e6) - 1);

        vm.expectEmit(address(spPrime));
        emit IFTMS.Redeem(4, bob, spPrime.convertReferenceValueToShares(500_000e6), spUSDC.convertToShares(500_000e6) - 1);

        // Redeem Request 5 (Partial)

        vm.expectEmit(address(spPrime));
        emit IERC20.Transfer(address(spPrime), address(0), spPrime.convertReferenceValueToShares(500_000e6) + 1);

        vm.expectEmit(address(spPrime));
        emit IFTMS.Redeem(5, cam, spPrime.convertReferenceValueToShares(500_000e6) + 1, spUSDC.convertToShares(500_000e6));  // Only 500k of the 600k is processed

        vm.prank(operator);
        spPrime.processPendingRedeems(maxShares, type(uint256).max);

        uint256 assetsRedeemed = 100_000e6 + 200_000e6 + 300_000e6 + 400_000e6 + 500_000e6 + 500_000e6;  // Only 500k of the last request is processed
        uint256 totalClaimable = 100_000e6 + 400_000e6 + 500_000e6;

        vaultState.totalValue             -= assetsRedeemed - 1;
        vaultState.totalClaimable         += totalClaimable - 5;
        vaultState.availableCapacityValue += assetsRedeemed - 1;
        vaultState.availableLiquidValue   -= assetsRedeemed - 8;

        vaultState.redeemRequests.pendingShareValue -= assetsRedeemed - 1;
        vaultState.redeemRequests.length            -= 5;
        vaultState.redeemRequests.processedCount    += 5;

        aliBalances.claimableAssetsOf += 100_000e6 + 400_000e6 - 3;

        bobBalances.savingsShareValue += 200_000e6 - 2;
        bobBalances.claimableAssetsOf += 500_000e6 - 2;

        camBalances.savingsShareValue += 300_000e6 + 500_000e6 - 3;

        vaultBalances.shareValue        -= assetsRedeemed - 1;
        vaultBalances.savingsShareValue += totalClaimable - 4;
        vaultBalances.savingsShareValue -= assetsRedeemed - 8;

        _assertVaultState();
        _assertAccountBalances(aliBalances);
        _assertAccountBalances(bobBalances);
        _assertAccountBalances(camBalances);
        _assertAccountBalances(vaultBalances);

        for (uint256 i = 0; i < 5; i++) {
            vm.expectRevert(IFTMS.InvalidRequestId.selector);
            spPrime.getPendingRedeemRequest(i);
        }

        _assertRedeemRequest(5, cam, 100_000e6 - 2);  // Partial fill
        _assertRedeemRequest(6, ali, 700_000e6 - 1);
        _assertRedeemRequest(7, bob, 800_000e6 - 1);
        _assertRedeemRequest(8, cam, 900_000e6 - 1);
        _assertRedeemRequest(9, ali, 1_000_000e6 - 2);

        vm.expectEmit(address(spPrime));
        emit IFTMS.ProcessPendingRedeems(operator, type(uint256).max, type(uint256).max);

        // Redeem Request 5 (Remainder)

        vm.expectEmit(address(spPrime));
        emit IERC20.Transfer(address(spPrime), address(0), spPrime.convertReferenceValueToShares(100_000e6) - 1);

        vm.expectEmit(address(spPrime));
        emit IFTMS.Redeem(5, cam, spPrime.convertReferenceValueToShares(100_000e6) - 1, spUSDC.convertToShares(100_000e6) - 2);

        // Redeem Request 6

        vm.expectEmit(address(spPrime));
        emit IERC20.Transfer(address(spPrime), address(0), spPrime.convertReferenceValueToShares(700_000e6));

        vm.expectEmit(address(spPrime));
        emit IFTMS.ClaimableAssetsIncreased(ali, spUSDC.convertToShares(700_000e6) - 1);

        vm.expectEmit(address(spPrime));
        emit IFTMS.Redeem(6, ali, spPrime.convertReferenceValueToShares(700_000e6), spUSDC.convertToShares(700_000e6) - 1);

        // Redeem Request 7

        vm.expectEmit(address(spPrime));
        emit IERC20.Transfer(address(spPrime), address(0), spPrime.convertReferenceValueToShares(800_000e6));

        vm.expectEmit(address(spPrime));
        emit IFTMS.ClaimableAssetsIncreased(bob, spUSDC.convertToShares(800_000e6) - 1);

        vm.expectEmit(address(spPrime));
        emit IFTMS.Redeem(7, bob, spPrime.convertReferenceValueToShares(800_000e6), spUSDC.convertToShares(800_000e6) - 1);

        // Redeem Request 8

        vm.expectEmit(address(spPrime));
        emit IERC20.Transfer(address(spPrime), address(0), spPrime.convertReferenceValueToShares(900_000e6));

        vm.expectEmit(address(spPrime));
        emit IFTMS.Redeem(8, cam, spPrime.convertReferenceValueToShares(900_000e6), spUSDC.convertToShares(900_000e6) - 1);

        // Redeem Request 9 (Partial)

        vm.expectEmit(address(spPrime));
        emit IERC20.Transfer(address(spPrime), address(0), spPrime.convertReferenceValueToShares(200_000e6) + 13);  // Only ~200k of the last 1MM deposit

        vm.expectEmit(address(spPrime));
        emit IFTMS.Redeem(9, ali, spPrime.convertReferenceValueToShares(200_000e6) + 13, spUSDC.convertToShares(200_000e6) + 12);

        vm.prank(operator);
        spPrime.processPendingRedeems(type(uint256).max, type(uint256).max);

        assetsRedeemed = 100_000e6 + 700_000e6 + 800_000e6 + 900_000e6 + 200_000e6;  // Remaining ~100k of request 5, then only ~200k of the last 1MM deposit
        totalClaimable = 700_000e6 + 800_000e6;

        vaultState.totalValue              = 800_000e6 - 14;
        vaultState.totalClaimable         += totalClaimable - 4;
        vaultState.availableCapacityValue += assetsRedeemed + 10;
        vaultState.availableLiquidValue    = 2;

        vaultState.redeemRequests.pendingShareValue -= assetsRedeemed + 10;
        vaultState.redeemRequests.length            -= 4;
        vaultState.redeemRequests.processedCount    += 4;

        aliBalances.savingsShareValue += 200_000e6 + 12;
        aliBalances.claimableAssetsOf += 700_000e6 - 2;

        bobBalances.claimableAssetsOf += 800_000e6 - 2;

        camBalances.savingsShareValue += 100_000e6 + 900_000e6 - 5;

        vaultBalances.shareValue        -= assetsRedeemed + 10;
        vaultBalances.savingsShareValue  = vaultState.totalClaimable + 3;

        _assertVaultState();
        _assertAccountBalances(aliBalances);
        _assertAccountBalances(bobBalances);
        _assertAccountBalances(camBalances);
        _assertAccountBalances(vaultBalances);

        for (uint256 i = 0; i < 9; i++) {
            vm.expectRevert(IFTMS.InvalidRequestId.selector);
            spPrime.getPendingRedeemRequest(i);
        }

        _assertRedeemRequest(9, ali, 800_000e6 - 15);  // Partial fill
    }

    function _getMaxRedeemableAmount(uint256 requestAmount, uint256 maxShares, uint256 sharesRedeemed)
        internal view returns (uint256 shares, uint256 assets, bool isPartial)
    {
        uint256 requestShares = spPrime.convertReferenceValueToShares(requestAmount);

        shares    = sharesRedeemed + requestShares > maxShares ? maxShares - sharesRedeemed : requestShares;
        isPartial = shares < requestShares;

        // USDC received by the owner: savings shares are rounded down in the vault's favour.
        assets = spUSDC.convertToAssets(spUSDC.convertToShares(spPrime.convertSharesToReferenceValue(shares)));
    }

    // The savings shares the vault transfers to pay out `shares`.
    function _savingsSharesPaid(uint256 shares) internal view returns (uint256) {
        return spUSDC.convertToShares(spPrime.convertSharesToReferenceValue(shares));
    }

    function _mockTransferRevert(uint256 shares, address owner) internal {
        vm.mockCallRevert(
            address(spUSDC),
            abi.encodeWithSelector(IERC20.transfer.selector, owner, _savingsSharesPaid(shares)),
            ""
        );
    }

    function _assumeUniqueAmount(address owner, uint256 savingsShares) internal {
        vm.assume(!amountToBeProcessed[owner][savingsShares]);

        amountToBeProcessed[owner][savingsShares] = true;
    }

    function testFuzz_processPendingRedeems(uint256 maxShareValue, uint256 maxRequests) external {
        maxShareValue = _bound(maxShareValue, 0, 2 * vaultState.redeemRequests.pendingShareValue);
        maxRequests   = _bound(maxRequests,   0, 2 * vaultState.redeemRequests.length);

        uint256 maxShares = spPrime.convertReferenceValueToShares(maxShareValue);

        uint256 sharesRedeemed;  // spPrime shares burned
        uint256 assetsRedeemed;  // USDC received by owners (directly or as claimable)
        uint256 totalClaimable;

        for (uint256 i = 0; i < maxRequests; ++i) {
            if (i == 0) {
                ( uint256 shares, uint256 assets, bool isPartial ) = _getMaxRedeemableAmount(100_000e6, maxShares, sharesRedeemed);

                _assumeUniqueAmount(ali, _savingsSharesPaid(shares));
                _mockTransferRevert(shares, ali);

                aliBalances.claimableAssetsOf += assets;
                totalClaimable                += assets;
                sharesRedeemed                += shares;
                assetsRedeemed                += assets;

                if (isPartial) break;
            }

            if (i == 1) {
                ( uint256 shares, uint256 assets, bool isPartial ) = _getMaxRedeemableAmount(200_000e6, maxShares, sharesRedeemed);

                _assumeUniqueAmount(bob, _savingsSharesPaid(shares));

                bobBalances.savingsShareValue += assets;
                sharesRedeemed     += shares;
                assetsRedeemed     += assets;

                if (isPartial) break;
            }

            if (i == 2) {
                ( uint256 shares, uint256 assets, bool isPartial ) = _getMaxRedeemableAmount(300_000e6, maxShares, sharesRedeemed);

                _assumeUniqueAmount(cam, _savingsSharesPaid(shares));

                camBalances.savingsShareValue += assets;
                sharesRedeemed     += shares;
                assetsRedeemed     += assets;

                if (isPartial) break;
            }

            if (i == 3) {
                ( uint256 shares, uint256 assets, bool isPartial ) = _getMaxRedeemableAmount(400_000e6, maxShares, sharesRedeemed);

                _assumeUniqueAmount(ali, _savingsSharesPaid(shares));
                _mockTransferRevert(shares, ali);

                aliBalances.claimableAssetsOf += assets;
                totalClaimable                += assets;
                sharesRedeemed                += shares;
                assetsRedeemed                += assets;

                if (isPartial) break;
            }

            if (i == 4) {
                ( uint256 shares, uint256 assets, bool isPartial ) = _getMaxRedeemableAmount(500_000e6, maxShares, sharesRedeemed);

                _assumeUniqueAmount(bob, _savingsSharesPaid(shares));
                _mockTransferRevert(shares, bob);

                bobBalances.claimableAssetsOf += assets;
                totalClaimable                += assets;
                sharesRedeemed                += shares;
                assetsRedeemed                += assets;

                if (isPartial) break;
            }

            if (i == 5) {
                ( uint256 shares, uint256 assets, bool isPartial ) = _getMaxRedeemableAmount(600_000e6, maxShares, sharesRedeemed);

                _assumeUniqueAmount(cam, _savingsSharesPaid(shares));

                camBalances.savingsShareValue += assets;
                sharesRedeemed     += shares;
                assetsRedeemed     += assets;

                if (isPartial) break;
            }

            if (i == 6) {
                ( uint256 shares, uint256 assets, bool isPartial ) = _getMaxRedeemableAmount(700_000e6, maxShares, sharesRedeemed);

                _assumeUniqueAmount(ali, _savingsSharesPaid(shares));
                _mockTransferRevert(shares, ali);

                aliBalances.claimableAssetsOf += assets;
                totalClaimable                += assets;
                sharesRedeemed                += shares;
                assetsRedeemed                += assets;

                if (isPartial) break;
            }

            if (i == 7) {
                ( uint256 shares, uint256 assets, bool isPartial ) = _getMaxRedeemableAmount(800_000e6, maxShares, sharesRedeemed);

                _assumeUniqueAmount(bob, _savingsSharesPaid(shares));
                _mockTransferRevert(shares, bob);

                bobBalances.claimableAssetsOf += assets;
                totalClaimable                += assets;
                sharesRedeemed                += shares;
                assetsRedeemed                += assets;

                if (isPartial) break;
            }

            if (i == 8) {
                ( uint256 shares, uint256 assets, bool isPartial ) = _getMaxRedeemableAmount(900_000e6, maxShares, sharesRedeemed);

                _assumeUniqueAmount(cam, _savingsSharesPaid(shares));

                camBalances.savingsShareValue += assets;
                sharesRedeemed     += shares;
                assetsRedeemed     += assets;

                if (isPartial) break;
            }

            if (i == 9) {
                // Only the last request can run into the vault's liquid assets (800k was taken in
                // `setUp`), so it can never be entirely fulfilled.
                uint256 liquidShares = sharesRedeemed + spPrime.convertReferenceValueToShares(vaultState.availableLiquidValue  - assetsRedeemed);
                uint256 fillable     = maxShares < liquidShares ? maxShares : liquidShares;

                ( uint256 shares, uint256 assets, ) = _getMaxRedeemableAmount(1_000_000e6, fillable, sharesRedeemed);

                _assumeUniqueAmount(ali, _savingsSharesPaid(shares));

                aliBalances.savingsShareValue += assets;
                sharesRedeemed     += shares;
                assetsRedeemed     += assets;

                break;
            }

            --vaultState.redeemRequests.length;
            ++vaultState.redeemRequests.processedCount;

            if (vaultState.redeemRequests.length == 0) break;
        }

        uint256 shareValueRedeemed = spPrime.convertSharesToReferenceValue(sharesRedeemed);

        vaultState.totalValue                       -= shareValueRedeemed;
        vaultState.totalClaimable                   += totalClaimable;
        vaultState.availableCapacityValue           += shareValueRedeemed;
        vaultState.availableLiquidValue             -= assetsRedeemed;
        vaultState.redeemRequests.pendingShareValue -= shareValueRedeemed;

        vaultBalances.shareValue        -= shareValueRedeemed;
        vaultBalances.savingsShareValue += totalClaimable;
        vaultBalances.savingsShareValue -= assetsRedeemed;

        vm.prank(operator);
        spPrime.processPendingRedeems(maxShares, maxRequests);

        _assertVaultState(10);
        _assertAccountBalances(aliBalances,   10);
        _assertAccountBalances(bobBalances,   10);
        _assertAccountBalances(camBalances,   10);
        _assertAccountBalances(vaultBalances, 10);
    }

    function test_processPendingRedeems_outOfLiquidity() external {
        uint256 pendingShares  = spPrime.pendingRedeemShares();
        uint256 processedCount = spPrime.processedRedeemCount();

        // The taker takes all the assets, so no redemption can be paid.
        _take(spPrime.availableLiquidAssets());

        assertEq(spPrime.availableLiquidAssets(), 0);

        _processPendingRedeems();

        // Nothing was filled and the request stays at the head of the queue.
        assertEq(spPrime.pendingRedeemShares(),  pendingShares);
        assertEq(spPrime.processedRedeemCount(), processedCount);
        assertEq(spUSDC.balanceOf(ali),          0);

        ( address owner_, , uint256 shares_ ) = spPrime.getPendingRedeemRequest(processedCount);

        assertEq(owner_,  ali);
        assertGt(shares_, 0);
    }

    function test_processPendingRedeems_zeroPayoutTransferFails() external {
        // One vault share is worth less than one asset unit, so it pays out zero.
        assertEq(spPrime.convertToAssets(1), 0);

        // A token that rejects zero transfers does not block the queue.
        vm.mockCallRevert(
            address(spUSDC),
            abi.encodeWithSelector(IERC20.transfer.selector, ali, 0),
            ""
        );

        uint256 pendingRedeemShares = spPrime.pendingRedeemShares();

        _processPendingRedeems(1, 1);

        assertEq(spPrime.pendingRedeemShares(),  pendingRedeemShares - 1);
        assertEq(spPrime.claimableAssetsOf(ali), 0);
    }

}
