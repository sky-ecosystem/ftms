// SPDX-License-Identifier: AGPL-3.0-or-later
pragma solidity ^0.8.34;

import { Initializable } from "../lib/oz/contracts/proxy/utils/Initializable.sol";

import { ERC1967Proxy, TestBase, FTMS } from "./TestBase.t.sol";

import { IFTMS } from "../src/IFTMS.sol";

import { FTMS } from "../src/FTMS.sol";

contract InitializeTests is TestBase {

    address internal deployer = makeAddr("deployer");

    FTMS internal implementation;

    function setUp() public override virtual {
        super.setUp();

        vm.prank(deployer);
        implementation = new FTMS();
    }

    function _deploy(uint256 minDeposit, uint256 minDepositCancellation, uint256 minRedeem)
        internal
        returns (IFTMS)
    {
        vm.prank(deployer);

        return FTMS(
            address(new ERC1967Proxy(
                address(implementation),
                abi.encodeCall(
                    IFTMS.initialize,
                    (
                        address(spUSDC),
                        address(spUSDC),
                        "FTMS USDC",
                        "ftmsUSDC",
                        admin,
                        minDeposit,
                        minDepositCancellation,
                        minRedeem
                    )
                )
            ))
        );
    }

    /**********************************************************************************************/
    /*** initialize                                                                             ***/
    /**********************************************************************************************/

    function test_initialize_zeroMinDeposit() external {
        vm.expectRevert(IFTMS.ZeroMinDeposit.selector);
        _deploy(0, 0, 0);
    }

    function test_initialize_zeroMinDepositCancellation() external {
        vm.expectRevert(IFTMS.ZeroMinDepositCancellation.selector);
        _deploy(1, 0, 0);
    }

    function test_initialize_zeroMinRedeem() external {
        vm.expectRevert(IFTMS.ZeroMinRedeem.selector);
        _deploy(1, 1, 0);
    }

    function test_initialize_alreadyInitialized() external {
        vm.expectRevert(Initializable.InvalidInitialization.selector);
        spPrime.initialize(address(spUSDC), address(spUSDC), "FTMS USDC", "ftmsUSDC", admin, 1, 1, 1);
    }

    function test_initialize_implementationDisabled() external {
        vm.expectRevert(Initializable.InvalidInitialization.selector);
        implementation.initialize(address(spUSDC), address(spUSDC), "FTMS USDC", "ftmsUSDC", admin, 1, 1, 1);
    }

    function test_initialize() external {
        address expectedProxy = vm.computeCreateAddress(deployer, vm.getNonce(deployer));

        vm.expectEmit(expectedProxy);
        emit IFTMS.Drip(uint192(RAY), 0);

        vm.expectEmit(expectedProxy);
        emit IFTMS.VSRSet(expectedProxy, RAY);

        vm.expectEmit(expectedProxy);
        emit IFTMS.VSRBoundsSet(expectedProxy, RAY, RAY);

        vm.expectEmit(expectedProxy);
        emit IFTMS.MinDepositSet(deployer, MINIMUM_DEPOSIT);

        vm.expectEmit(expectedProxy);
        emit IFTMS.MinDepositCancellationSet(deployer, MINIMUM_DEPOSIT_CANCELLATION);

        vm.expectEmit(expectedProxy);
        emit IFTMS.MinRedeemSet(deployer, MINIMUM_REDEEM);

        IFTMS vault = _deploy(MINIMUM_DEPOSIT, MINIMUM_DEPOSIT_CANCELLATION, MINIMUM_REDEEM);

        assertEq(address(vault), expectedProxy);

        assertEq(vault.asset(),           address(spUSDC));
        assertEq(vault.referenceOracle(), address(spUSDC));
        assertEq(vault.name(),            "FTMS USDC");
        assertEq(vault.symbol(),          "ftmsUSDC");
        assertEq(vault.decimals(),        6);

        assertTrue(vault.hasRole(DEFAULT_ADMIN_ROLE, admin));

        assertEq(vault.chi(),    RAY);
        assertEq(vault.rho(),    vm.getBlockTimestamp());
        assertEq(vault.vsr(),    RAY);
        assertEq(vault.minVSR(), RAY);
        assertEq(vault.maxVSR(), RAY);

        assertEq(vault.minDeposit(),             MINIMUM_DEPOSIT);
        assertEq(vault.minDepositCancellation(), MINIMUM_DEPOSIT_CANCELLATION);
        assertEq(vault.minRedeem(),              MINIMUM_REDEEM);
    }

    /**********************************************************************************************/
    /*** decimals                                                                               ***/
    /**********************************************************************************************/

    function test_initialize_decimals_noReferenceOracle() external {
        address asset = _mockToken("asset", 18);

        // The reference unit is the asset itself.
        assertEq(_deploy(asset, address(0)).decimals(), 18);
    }

    function test_initialize_decimals_referenceOracle() external {
        address asset  = _mockToken("asset",  18);
        address oracle = _mockOracle(_mockToken("reference", 6));

        // The reference unit is the oracle's asset, whatever the asset's decimals.
        assertEq(_deploy(asset, oracle).decimals(), 6);
    }

    function test_initialize_decimals_referenceOracleWithoutAsset() external {
        address asset  = _mockToken("asset", 6);
        address oracle = makeAddr("oracle");

        vm.etch(oracle, hex"00");

        vm.expectRevert();
        _deploy(asset, oracle);
    }

    /**********************************************************************************************/
    /*** asset is the vault                                                                     ***/
    /**********************************************************************************************/

    function test_initialize_assetIsVault_noReferenceOracle() external {
        address expectedProxy = vm.computeCreateAddress(deployer, vm.getNonce(deployer));

        // `decimals()` is called on the proxy before it has code.
        vm.expectRevert();
        _deploy(expectedProxy, address(0));
    }

    function test_initialize_assetIsVault_referenceOracle() external {
        address user          = makeAddr("user");
        address oracle        = _mockOracle(_mockToken("reference", 6));
        address expectedProxy = vm.computeCreateAddress(deployer, vm.getNonce(deployer));

        IFTMS vault = _deploy(expectedProxy, oracle);

        assertEq(vault.asset(), address(vault));

        vm.prank(admin);
        FTMS(address(vault)).grantRole(WARDEN_ROLE, warden);

        vm.prank(warden);
        vault.setAccountStatus(user, IFTMS.AccountStatus.REGISTERED);

        // Pulling the asset is a transfer of the vault's own shares to itself, which is rejected.
        vm.prank(user);
        vm.expectRevert("FTMS/invalid-address");
        vault.requestDeposit(1, 0);
    }

    function _deploy(address asset, address oracle) internal returns (IFTMS) {
        vm.prank(deployer);

        return FTMS(
            address(new ERC1967Proxy(
                address(implementation),
                abi.encodeCall(
                    IFTMS.initialize,
                    (asset, oracle, "FTMS", "ftms", admin, 1, 1, 1)
                )
            ))
        );
    }

    function _mockToken(string memory label, uint8 decimals) internal returns (address token) {
        token = makeAddr(label);

        vm.etch(token, hex"00");
        vm.mockCall(token, abi.encodeWithSignature("decimals()"), abi.encode(decimals));
    }

    function _mockOracle(address referenceAsset) internal returns (address oracle) {
        oracle = makeAddr("oracle");

        vm.etch(oracle, hex"00");
        vm.mockCall(oracle, abi.encodeWithSignature("asset()"), abi.encode(referenceAsset));
    }

}
