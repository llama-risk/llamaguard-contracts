# Caps deployment scripts

One set of steps for every caps deployment. Each step reads `config/<label>.json`, the asset values file it names in
`assets/`, and the deployment so far in `deployments/<label>.json`.

| Step | Script                    | What it does                                                                                                                      |
| ---- | ------------------------- | --------------------------------------------------------------------------------------------------------------------------------- |
| 0    | `0_DeployShadow.s.sol`    | Shadow deployments only: our own AgentHub and a ShadowPool in front of the real Pool                                              |
| 1    | `1_DeployCaps.s.sol`      | RiskOracle, Router, registry, RVM, reducer, raise and cut agents. Constructors only                                               |
| 2    | `2_WireCaps.s.sol`        | One-time connections: RiskOracle, Router roles, both agents on the hub, RVM agents and bounds, market                             |
| 3    | `3_ConfigureAssets.s.sol` | First values of each borrow cap key: RVM entry, then registry key. Checks coverage of the reserves                                |
| 4    | `4_AddRoute.s.sol`        | Router route and throttle off, in the same sitting as `cre workflow deploy`                                                       |
| 5    | `5_DeployForwarder.s.sol` | Production only: the CapsBorrowForwarder (owner, first caller, `maxRaiseBuffers`, `minRaiseDelay`); RISK_ADMIN comes from the AIP |

A call is sent when the broadcaster holds the role on chain, and printed as a Safe batch otherwise. On staging the hot
wallet holds every role. On production the same steps print the batches for the Safes and the AIP.

## Running a step

```bash
export CAPS_DEPLOYMENT=arbitrum-core-staging ETH_FROM=<deployer in the config>
forge script script/risk-oracles/caps/1_DeployCaps.s.sol \
  --rpc-url "$ARBITRUM_RPC_URL" --account <keystore> --sender "$ETH_FROM"
```

Without `--broadcast` it is a dry run: the addresses are simulated and `deployments/` is not written. Add
`--broadcast --verify` once the dry run looks right, then commit the deployment file.

Step 4 takes the workflow id and name that `cre workflow hash` prints for the exact wasm and config being deployed:

```bash
forge script script/risk-oracles/caps/4_AddRoute.s.sol --sig "run(bytes32,bytes10)" <workflowId> <workflowName> \
  --rpc-url "$ARBITRUM_RPC_URL" --account <keystore> --sender "$ETH_FROM" --broadcast
```

## Files

- **Config.** Market, roles, agent timing, RVM bounds, registry defaults and the route. Any `"TODO"`, address or number,
  stops the step that reads it before it sends anything. Step 1 reads only the market's addresses and the roles, so the
  contracts can be deployed and verified while the risk parameters are still `"TODO"`.
- **Asset values.** Per borrowable reserve: `maxCap` (`"current"` is the cap the stack sees when step 3 runs),
  `maxHeadroom` in whole tokens, `alphaBps`, `cutBandBps`. Reserves that are not borrowable go in `skip`. Step 3 reverts
  if a borrowable reserve is in neither list. Later changes go through llamaguard-ci with the same fields.
- **Deployments.** Written by steps 0 to 2 on a real broadcast only.

## Production: Arbitrum Core

`config/arbitrum-core-production.json` runs on the real Pool and Aave's AgentHub. The deployer only holds the RiskOracle
and the Router until it hands them over, so most calls print instead of sending:

| Who                                | Holds                                                         | Signs                                                                              |
| ---------------------------------- | ------------------------------------------------------------- | ---------------------------------------------------------------------------------- |
| Deployer (prod EOA)                | RiskOracle and Router until the hand-over                     | step 1, the RiskOracle and Router calls of step 2                                  |
| Aave Executor lvl 1                | AgentHub, RVM and registry owner                              | the AIP: agent registration, RVM agents, bounds and entries (printed by steps 2-3) |
| `LLAMARISK_RISK_ORACLE_ADMIN_SAFE` | RiskOracle and Router owner, Router updater, registry updater | registry market and reserves, Router `acceptOwnership`, route throttle and routes  |
| Protocol Guardian                  | agent admin, Router guardian                                  | nothing at deployment                                                              |

The deployer is the fresh prod EOA `0x95e6dEEb6863Adb187969De2f8B163E6536B52BA`. Order:

1. Step 1 from the prod EOA, `--broadcast --verify`. Commit `deployments/arbitrum-core-production.json`.
2. Step 2. The deployer sends the RiskOracle and Router calls and starts both hand-overs. It prints the AIP batch
   (executor) and the admin Safe batch (registry market). The agent ids are predicted from the hub's agent count; the
   AIP reverts if they differ.
3. Step 3. Sends nothing; prints the RVM entries (AIP) and the registry reserves (admin Safe).
4. Step 5: the forwarder, owned by the executor with the Risk Council Safe as caller (12 buffers per raise, 36 hours
   between raises).

Activation, in this order. The keeper route goes last: once it is live it cuts every cap above debt plus one buffer, so
raises must already be landing.

1. Admin Safe: `acceptOwnership` on the Router, before the AIP is submitted.
2. The AIP executes: agents 3 and 4, RISK_ADMIN for both agents and the forwarder, the RVM entries.
3. Admin Safe: the registry market and reserves, through a llamaguard-ci request. CI refuses a reserve without an RVM
   entry, so this comes after the AIP.
4. Aave CRE Safe: secrets and the raise workflow deploy (llamaguard-risk-oracles,
   `deployments/arbitrum-core-caps-production`). Admin Safe: the raise route and its throttle off. Check that the first
   runs land before going on.
5. Aave CRE Safe: the cut keeper deploy. Admin Safe: the keeper route and its throttle off. The first keeper run cuts
   the day-one caps.

With the Safe as owner, step 4 of the scripts prints the raise route and its throttle as a Safe batch. The keeper route
has the cut agent only and the same bulk publish selector (it sends an empty report):

```bash
cast calldata 'addRoute(bytes32,address,address,bytes10,address,bytes4,address,uint256[],uint64)' \
  <keeperWorkflowId> <forwarder> <workflowOwner> <keeperWorkflowName> <riskOracle> 0x031ed79c <agentHub> \
  '[<cutAgentId>]' 360
```

Workflow ids come from `cre workflow hash --public_key <workflowOwner>` with the production configs.

## Production: Ethereum Core

`config/ethereum-core-production.json` runs on the Core Pool and Aave's AgentHub (`MiscEthereum.AGENT_HUB`). Executor
lvl 1 owns the AgentHub, RVM and registry. The admin Safe `0x1a02…5471` owns the RiskOracle and the Router and is their
updater. The Protocol Guardian is agent admin and Router guardian, and the Risk Council is the Risk Steward's
`0x47c7…0fA8`. The deployer is `0x6280…2a51`.

The config's `router` reuses the PT Router `0x1D85…3507` (`MiscEthereum.LLAMARISK_RISK_ORACLE_ROUTER`), which already
has the admin Safe as owner and updater and the Protocol Guardian as guardian. Step 1 deploys no Router, step 2 only
authorises it on the new RiskOracle, and the caps routes are added through llamaguard-ci.

The parameters are Arbitrum Core's. Only the values that come from L_max are `"TODO"`: each reserve's `maxHeadroom` and
the forwarder's `maxRaiseBuffers`, so steps 2, 3 and 5 stop on the first `"TODO"`. `assets/ethereum-core-production.json`
lists every reserve of the Pool except GHO.

## Shadow deployments

With `"shadow": true` the stack runs on a ShadowPool (`src/staging/ShadowPool.sol`): every read is the real Pool's,
except the borrow cap, which is Aave's until one of our agents writes it. Nothing reaches Aave.

Tests: `tests/staging/`. The Arbitrum fork test runs steps 0 to 4 on the staging config:

```bash
ARBITRUM_RPC_URL=... FOUNDRY_PROFILE=fork forge test --match-path 'tests/staging/*'
```
