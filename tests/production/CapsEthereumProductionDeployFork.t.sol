// SPDX-License-Identifier: MIT
pragma solidity 0.8.27;

import { Test } from "forge-std/Test.sol";
import { RiskOracle } from "aave-v3-risk-stewards/contracts/dependencies/RiskOracle.sol";
import { LlamaguardRiskOracleRouter } from "../../src/LlamaguardRiskOracleRouter.sol";
import { CapsRangeValidationModuleV3 } from "../../src/caps-oracle/CapsRangeValidationModuleV3.sol";
import { CapsParameterRegistry } from "../../src/caps-oracle/CapsParameterRegistry.sol";
import { ICapsRangeValidationModule as IRvm } from "../../src/caps-oracle/interfaces/ICapsRangeValidationModule.sol";
import { CapsConfig } from "../../script/risk-oracles/caps/CapsConfig.sol";
import { CapsDeployment } from "../../script/risk-oracles/caps/CapsDeployment.sol";
import { DeployCaps } from "../../script/risk-oracles/caps/1_DeployCaps.s.sol";
import { WireCaps } from "../../script/risk-oracles/caps/2_WireCaps.s.sol";

/// @notice Steps 1 and 2 on an Ethereum fork with the committed production config. Step 1 runs with the risk
///         parameters still `"TODO"`; step 2 gets example values in their place. Runs with `FOUNDRY_PROFILE=fork`
///         and `ETH_RPC_URL` set, and is skipped otherwise.
contract CapsEthereumProductionDeployForkTest is Test {
    string internal constant LABEL = "ethereum-core-production";
    /// @dev MiscEthereum.LLAMARISK_RISK_ORACLE_ROUTER, the PT Router on Ethereum Core, reused for the caps routes.
    address internal constant PT_ROUTER = 0x1D85000D54ea1185C43E4f2b32833524d3cF3507;

    bool internal forked;

    function setUp() public {
        string memory rpc = vm.envOr("ETH_RPC_URL", string(""));
        if (bytes(rpc).length == 0 || keccak256(bytes(vm.envOr("FOUNDRY_PROFILE", string("")))) != keccak256("fork")) {
            return;
        }
        vm.createSelectFork(rpc);
        forked = true;
    }

    function test_deployCaps_withTodoParameters() public {
        vm.skip(!forked);
        CapsConfig.Config memory config = CapsConfig.loadContracts(LABEL);
        CapsDeployment.Deployment memory empty;

        CapsDeployment.Deployment memory d = new DeployCaps().deploy(config, empty, config.roles.deployer);

        CapsRangeValidationModuleV3 rvm = CapsRangeValidationModuleV3(d.rvm);
        assertEq(rvm.owner(), config.roles.rvmOwner);
        assertEq(rvm.AGENT_HUB(), config.market.agentHub);
        assertEq(rvm.POOL(), config.market.pool);
        assertEq(rvm.riskCouncil(), config.roles.riskCouncil);
        assertEq(rvm.BORROW_UPDATE_TYPE_HASH(), keccak256(bytes("BorrowCapUpdate_Core")));

        CapsParameterRegistry registry = CapsParameterRegistry(d.registry);
        assertEq(registry.owner(), config.roles.registryOwner);
        assertEq(registry.updater(), config.roles.registryUpdater);

        assertEq(d.router, PT_ROUTER, "the PT Router is reused, not deployed");
        assertTrue(d.riskOracle != address(0) && d.reducer != address(0));
        assertTrue(d.raiseAgent != address(0) && d.cutAgent != address(0) && d.raiseAgent != d.cutAgent);
    }

    /// @dev The deployer authorises the PT Router on the new RiskOracle and hands the RiskOracle to the admin Safe.
    ///      The PT Router already has the caps roles, so it gets no calls; the AgentHub, RVM and registry calls are
    ///      printed for the AIP and the admin Safe.
    function test_wireCaps_reusesThePtRouter() public {
        vm.skip(!forked);
        CapsConfig.Config memory config = CapsConfig.loadContracts(LABEL);
        config.market.expirationSeconds = 60;
        config.market.tauSeconds = 30 minutes;
        config.market.bounds =
            IRvm.Bounds({ alphaBpsLimit: 2000, cutBandBpsLimit: 2000, maxIncreaseBps: 5000, cooldown: 1 days });
        config.market.defaults.enabled = true;
        config.market.defaults.triggerBps = 2000;
        config.market.defaults.marginBps = 100;
        config.market.defaults.minMarginTokens = 1;
        LlamaguardRiskOracleRouter router = LlamaguardRiskOracleRouter(PT_ROUTER);
        assertEq(router.owner(), config.roles.routerOwner);
        assertEq(router.updater(), config.roles.routerUpdater);
        assertEq(router.guardian(), config.roles.routerGuardian);

        CapsDeployment.Deployment memory empty;
        address deployer = config.roles.deployer;
        CapsDeployment.Deployment memory d = new DeployCaps().deploy(config, empty, deployer);
        d = new WireCaps().wire(config, d, deployer);

        RiskOracle oracle = RiskOracle(d.riskOracle);
        assertTrue(oracle.isAuthorized(PT_ROUTER), "the PT Router may publish");
        assertEq(oracle.owner(), config.roles.riskOracleOwner, "handed to the admin Safe");
        assertEq(router.owner(), config.roles.routerOwner, "the PT Router keeps its owner");
        assertEq(d.cutAgentId, d.raiseAgentId + 1);
    }
}
