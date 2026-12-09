// SPDX-License-Identifier: MIT
pragma solidity 0.8.27;

import { Test } from "forge-std/Test.sol";
import { CapsRangeValidationModuleV3 } from "../../src/caps-oracle/CapsRangeValidationModuleV3.sol";
import { CapsParameterRegistry } from "../../src/caps-oracle/CapsParameterRegistry.sol";
import { CapsConfig } from "../../script/risk-oracles/caps/CapsConfig.sol";
import { CapsDeployment } from "../../script/risk-oracles/caps/CapsDeployment.sol";
import { DeployCaps } from "../../script/risk-oracles/caps/1_DeployCaps.s.sol";

/// @notice Step 1 on an Ethereum fork with the committed production config, whose risk parameters are still `"TODO"`.
///         Runs with `FOUNDRY_PROFILE=fork` and `ETH_RPC_URL` set, and is skipped otherwise.
contract CapsEthereumProductionDeployForkTest is Test {
    string internal constant LABEL = "ethereum-core-production";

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

        assertTrue(d.riskOracle != address(0) && d.router != address(0) && d.reducer != address(0));
        assertTrue(d.raiseAgent != address(0) && d.cutAgent != address(0) && d.raiseAgent != d.cutAgent);
    }
}
