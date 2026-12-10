// SPDX-License-Identifier: MIT
pragma solidity 0.8.27;

import { Test } from "forge-std/Test.sol";
import { CapsConfig } from "../../script/risk-oracles/caps/CapsConfig.sol";

/// @notice The Ethereum Core production config: the parameters are Arbitrum Core's, and only the values that come from
///         L_max (each reserve's maxHeadroom and the forwarder's maxRaiseBuffers) are still `"TODO"`, so the steps that
///         read them revert on the first one.
contract CapsEthereumProductionConfigTest is Test {
    string internal constant LABEL = "ethereum-core-production";

    address internal constant EXECUTOR = 0x5300A1a15135EA4dc7aD5a167152C01EFc9b192A; // GovernanceV3Ethereum lvl 1
    address internal constant PROTOCOL_GUARDIAN = 0x2CFe3ec4d5a6811f4B8067F0DE7e47DfA938Aa30; // MiscEthereum
    address internal constant ADMIN_SAFE = 0x1a0267E9E5929a5914Ae9DbBf23Bc07B14365471; // LLAMARISK_RISK_ORACLE_ADMIN_SAFE
    /// @dev RISK_COUNCIL() of AaveV3Ethereum.RISK_STEWARD, as Arbitrum's is its Risk Steward's council.
    address internal constant RISK_COUNCIL = 0x47c71dFEB55Ebaa431Ae3fbF99Ea50e0D3d30fA8;

    function test_ethereum_market() public view {
        CapsConfig.Market memory m = CapsConfig.loadContracts(LABEL).market;
        assertEq(m.chainId, 1);
        assertFalse(m.shadow, "the real Pool");
        assertEq(m.pool, 0x87870Bca3F3fD6335C3F4ce8392D69350B4fA4E2, "AaveV3Ethereum.POOL");
        assertEq(m.agentHub, 0x95E3015c67EF62B866cC28ca5A9AB5017A55e336, "MiscEthereum.AGENT_HUB");
        assertEq(m.configEngine, 0xEaFAeFa93c6aaBd5ab7E76F4c37Aebe9da1e8318, "AaveV3Ethereum.CONFIG_ENGINE");
        assertEq(
            m.router, 0x1D85000D54ea1185C43E4f2b32833524d3cF3507, "MiscEthereum.LLAMARISK_RISK_ORACLE_ROUTER, reused"
        );
        assertEq(CapsConfig.borrowUpdateType(m), "BorrowCapUpdate_Core");
        assertEq(m.assets, "ethereum-core-production");
    }

    /// @dev The same split as Arbitrum: the executor owns the hub, RVM and registry, the admin Safe the RiskOracle
    ///      and the Router, the Protocol Guardian is agent admin and Router guardian.
    function test_ethereum_roles() public view {
        CapsConfig.Roles memory r = CapsConfig.loadContracts(LABEL).roles;
        assertEq(r.deployer, 0x628016fbdfF8cfAC187c7cb454Ca901FC2fD2a51, "a fresh EOA for Ethereum Core");
        assertEq(r.agentHubOwner, EXECUTOR);
        assertEq(r.rvmOwner, EXECUTOR);
        assertEq(r.registryOwner, EXECUTOR);
        assertEq(r.agentAdmin, PROTOCOL_GUARDIAN);
        assertEq(r.routerGuardian, PROTOCOL_GUARDIAN);
        assertEq(r.riskOracleOwner, ADMIN_SAFE);
        assertEq(r.routerOwner, ADMIN_SAFE);
        assertEq(r.routerUpdater, ADMIN_SAFE);
        assertEq(r.registryUpdater, ADMIN_SAFE);
        assertEq(r.riskCouncil, RISK_COUNCIL);
        assertEq(r.shadowPoolOwner, address(0));
    }

    /// @dev Same agent timing, RVM bounds and registry defaults as Arbitrum Core.
    function test_ethereum_parametersMatchArbitrum() public view {
        CapsConfig.Market memory m = CapsConfig.loadMarket(LABEL);
        CapsConfig.Market memory arbitrum = CapsConfig.loadMarket("arbitrum-core-production");
        assertEq(m.expirationSeconds, 60);
        assertEq(m.tauSeconds, 1800);
        assertEq(m.expirationSeconds, arbitrum.expirationSeconds);
        assertEq(m.tauSeconds, arbitrum.tauSeconds);
        assertEq(abi.encode(m.bounds), abi.encode(arbitrum.bounds), "bounds");
        assertEq(abi.encode(m.defaults), abi.encode(arbitrum.defaults), "defaults");
    }

    /// @dev Steps 2 and 3 load the assets, so neither can run before maxHeadroom is set.
    function test_ethereum_headroomIsTodo() public {
        vm.expectRevert(bytes("CapsConfig: .reserves[0].maxHeadroom is TODO"));
        this.load();
        vm.expectRevert(bytes("CapsConfig: .reserves[0].maxHeadroom is TODO"));
        this.loadAssets();
    }

    /// @dev Alpha and cut band of 10% on every reserve, and the live cap as maxCap except where the cap is 0 (no cap).
    function test_ethereum_assets() public view {
        string memory json = vm.readFile(string.concat(CapsConfig.DIR, "assets/", LABEL, ".json"));
        uint256 count;
        while (vm.keyExistsJson(json, string.concat(".reserves[", vm.toString(count), "]"))) ++count;
        assertEq(count, 67, "every reserve of the Pool except GHO");
        assertEq(
            vm.parseJsonAddress(json, ".skip[0].asset"), 0x40D16FC0246aD3160Ccc09B8D0D3A2cD28aE6C2f, "GHO is excluded"
        );
        assertEq(vm.parseJsonAddress(json, ".reserves[0].asset"), 0xC02aaA39b223FE8D0A0e5C4F27eAD9083C756Cc2, "WETH");

        uint256 noCap;
        for (uint256 i; i < count; ++i) {
            string memory key = string.concat(".reserves[", vm.toString(i), "]");
            assertEq(vm.parseJsonUint(json, string.concat(key, ".alphaBps")), 1000);
            assertEq(vm.parseJsonUint(json, string.concat(key, ".cutBandBps")), 1000);
            string memory maxCap = vm.parseJsonString(json, string.concat(key, ".maxCap"));
            if (keccak256(bytes(maxCap)) != keccak256("current")) {
                assertEq(maxCap, "1");
                ++noCap;
            }
        }
        assertEq(noCap, 3, "AAVE, sUSDe and tETH");
    }

    function test_ethereum_route() public view {
        string memory json = vm.readFile(string.concat(CapsConfig.DIR, "config/", LABEL, ".json"));
        assertEq(
            vm.parseJsonAddress(json, ".route.forwarder"),
            0x0b93082D9b3C7C97fAcd250082899BAcf3af3885,
            "Ethereum KeystoneForwarder, as in the Ethereum PT workflows"
        );
        assertEq(
            vm.parseJsonAddress(json, ".route.workflowOwner"),
            0x73494691C9B28b91A0b4C9dF213c1893fddA3a3B,
            "Aave CRE workflow owner"
        );
        assertEq(CapsConfig.loadRoute(LABEL).maxReportAgeSeconds, 360);
    }

    function test_ethereum_forwarder() public {
        string memory json = vm.readFile(string.concat(CapsConfig.DIR, "config/", LABEL, ".json"));
        assertEq(vm.parseJsonAddress(json, ".forwarder.owner"), EXECUTOR, "same owner as the AgentHub");
        assertEq(vm.parseJsonAddress(json, ".forwarder.caller"), RISK_COUNCIL);
        assertEq(vm.parseJsonUint(json, ".forwarder.minRaiseDelaySeconds"), 129_600, "36h, as on Arbitrum");
        vm.expectRevert(bytes("CapsConfig: .forwarder.maxRaiseBuffers is TODO"));
        this.loadForwarder();
    }

    function load() external view returns (CapsConfig.Config memory) {
        return CapsConfig.load(LABEL);
    }

    function loadAssets() external view returns (CapsConfig.Assets memory) {
        return CapsConfig.loadAssets(LABEL);
    }

    function loadForwarder() external view returns (CapsConfig.Forwarder memory) {
        return CapsConfig.loadForwarder(LABEL);
    }
}
