# DemosLedger

**Tamper-evident voting infrastructure for presidential primaries and general election integrity.**

DemosLedger is a Clarity smart contract deployed on the Stacks blockchain that records every ballot as an immutable ledger entry. Each vote includes a SHA-256 content hash for tamper detection, creating a verifiable audit trail that any observer can independently validate. The contract supports the full election lifecycle -- creation, candidate registration, voter registration, ballot casting, and result certification.

---

## Table of Contents

- [Features](#features)
- [Architecture Overview](#architecture-overview)
- [Election Lifecycle](#election-lifecycle)
- [Contract Functions](#contract-functions)
  - [Admin Functions](#admin-functions)
  - [Election Management](#election-management)
  - [Voter Registration](#voter-registration)
  - [Voting](#voting)
  - [Read-Only Functions](#read-only-functions)
- [Error Codes](#error-codes)
- [Data Maps and Storage](#data-maps-and-storage)
- [Installation](#installation)
- [Testing](#testing)
- [Deployment](#deployment)
- [Security Considerations](#security-considerations)
- [License](#license)

---

## Features

- **Immutable ballot records**: Every vote is written on-chain and cannot be altered after submission.
- **Tamper evidence via content hashing**: Each ballot carries a SHA-256 hash (`buff 32`) that can be independently verified against the on-chain record.
- **Sequential audit trail**: Ballots are stored with a per-election sequence number, enabling ordered reconstruction of the voting record.
- **Full election lifecycle management**: Supports creation, activation, closing, and certification of elections.
- **Primary and general election support**: The `election-type` field distinguishes between `"primary"` and `"general"` elections.
- **Block-height-based voting windows**: Voting is constrained to a defined range of Stacks block heights, providing deterministic open/close enforcement.
- **Role-based access control**: A two-tier admin model with a contract owner and delegated administrators.
- **Double-vote prevention**: The contract enforces one ballot per registered voter per election.
- **Voter registration gating**: Only pre-registered voters may cast ballots, and registration is admin-controlled.
- **Up to 10 candidates per election**: A defined cap prevents unbounded map growth.

---

## Architecture Overview

```
+---------------------+
|   Contract Owner    |
+----------+----------+
           |
           | add/remove
           v
+---------------------+       +---------------------+
|   Administrators    |------>|  Election Registry   |
+---------------------+       +----------+----------+
       |       |                         |
       |       |  add candidates         |
       |       +------------------------>+
       |                                 |
       |  register voters               |
       +---------------+                |
                       v                v
              +-----------------+  +-----------+
              | Registered      |  | Candidates|
              | Voters          |  +-----------+
              +--------+--------+
                       |
                       | cast-ballot
                       v
              +-----------------+
              |  Ballot Ledger  |
              |  (immutable)    |
              +-----------------+
              |  Ballot         |
              |  Sequence       |
              |  (audit trail)  |
              +-----------------+
```

---

## Election Lifecycle

An election progresses through four states in strict order:

| Status Code | Label       | Description                                      |
|-------------|-------------|--------------------------------------------------|
| `u0`        | CREATED     | Election defined. Candidates can be added.        |
| `u1`        | ACTIVE      | Voting is open. No new candidates may be added.   |
| `u2`        | ENDED       | Voting is closed. Results are pending review.      |
| `u3`        | CERTIFIED   | Results are final and immutable.                   |

State transitions:

```
CREATED --> ACTIVE --> ENDED --> CERTIFIED
```

- Candidates can only be added while status is `CREATED`.
- Voters can be registered while status is `CREATED` or `ACTIVE`.
- Ballots can only be cast while status is `ACTIVE` and the current block height falls within the election window.

---

## Contract Functions

### Admin Functions

#### `add-administrator`

Grants administrator privileges to a principal.

| Parameter | Type        | Description                          |
|-----------|-------------|--------------------------------------|
| `admin`   | `principal` | The address to grant admin rights to |

**Access**: Contract owner only.

**Returns**: `(ok true)` on success.

---

#### `remove-administrator`

Revokes administrator privileges from a principal.

| Parameter | Type        | Description                            |
|-----------|-------------|----------------------------------------|
| `admin`   | `principal` | The address to revoke admin rights from|

**Access**: Contract owner only.

**Returns**: `(ok true)` on success.

---

### Election Management

#### `create-election`

Creates a new election with a title, type, and block-height voting window.

| Parameter        | Type                 | Description                                         |
|------------------|----------------------|-----------------------------------------------------|
| `title`          | `(string-ascii 80)`  | Human-readable election name                         |
| `election-type`  | `(string-ascii 20)`  | Election category, e.g. `"primary"` or `"general"`  |
| `start-height`   | `uint`               | Stacks block height when voting opens                |
| `end-height`     | `uint`               | Stacks block height when voting closes               |

**Access**: Administrators only.

**Validation**: `end-height` must be greater than `start-height`.

**Returns**: `(ok uint)` -- the new election ID.

---

#### `add-candidate`

Registers a candidate within an election. Candidates can only be added before the election is activated.

| Parameter      | Type                 | Description                  |
|----------------|----------------------|------------------------------|
| `election-id`  | `uint`               | Target election identifier   |
| `name`         | `(string-ascii 60)`  | Candidate display name       |
| `party`        | `(string-ascii 30)`  | Party affiliation            |

**Access**: Administrators only.

**Validation**: Election must be in `CREATED` status. Maximum of 10 candidates per election.

**Returns**: `(ok uint)` -- the new candidate ID within the election.

---

#### `activate-election`

Transitions an election from `CREATED` to `ACTIVE`, opening it for voting.

| Parameter      | Type   | Description                |
|----------------|--------|----------------------------|
| `election-id`  | `uint` | Target election identifier |

**Access**: Administrators only.

**Validation**: Election must be in `CREATED` status and have at least one candidate.

**Returns**: `(ok true)` on success.

---

#### `end-election`

Transitions an election from `ACTIVE` to `ENDED`, closing it for voting.

| Parameter      | Type   | Description                |
|----------------|--------|----------------------------|
| `election-id`  | `uint` | Target election identifier |

**Access**: Administrators only.

**Validation**: Election must be in `ACTIVE` status.

**Returns**: `(ok true)` on success.

---

#### `certify-election`

Transitions an election from `ENDED` to `CERTIFIED`, finalizing results.

| Parameter      | Type   | Description                |
|----------------|--------|----------------------------|
| `election-id`  | `uint` | Target election identifier |

**Access**: Administrators only.

**Validation**: Election must be in `ENDED` status.

**Returns**: `(ok true)` on success.

---

### Voter Registration

#### `register-voter`

Registers a principal as an eligible voter for a specific election.

| Parameter      | Type        | Description                        |
|----------------|-------------|------------------------------------|
| `election-id`  | `uint`      | Target election identifier         |
| `voter`        | `principal` | The address to register as a voter |

**Access**: Administrators only.

**Validation**: Election must be in `CREATED` or `ACTIVE` status. Voter must not already be registered for the election.

**Returns**: `(ok true)` on success.

---

### Voting

#### `cast-ballot`

Records an immutable, tamper-evident ballot on-chain. This is the core function of DemosLedger.

| Parameter      | Type        | Description                                                  |
|----------------|-------------|--------------------------------------------------------------|
| `election-id`  | `uint`      | Target election identifier                                   |
| `candidate-id` | `uint`      | The candidate the voter selects                              |
| `ballot-hash`  | `(buff 32)` | SHA-256 hash of ballot content for off-chain tamper evidence |

**Access**: Any registered voter for the given election.

**Validation**:
- Election must be in `ACTIVE` status.
- Current block height must be within `[start-height, end-height]`.
- Caller must be a registered voter for the election.
- Caller must not have already voted in the election.
- Candidate must exist in the election.

**Side effects**:
1. Writes ballot to the `ballots` map (keyed by election + voter).
2. Writes ballot to the `ballot-sequence` map (keyed by election + sequential index).
3. Increments the candidate's `vote-count`.
4. Increments the election's `total-votes`.
5. Increments the global `total-ballots-cast` counter.

**Returns**: `(ok { election-id: uint, sequence: uint, ballot-hash: (buff 32) })` -- confirmation of the recorded vote.

---

### Read-Only Functions

| Function                  | Parameters                                           | Returns                          | Description                                                       |
|---------------------------|------------------------------------------------------|----------------------------------|-------------------------------------------------------------------|
| `get-election`            | `election-id: uint`                                  | `(optional {...})` election data | Retrieves full election metadata.                                 |
| `get-candidate`           | `election-id: uint`, `candidate-id: uint`            | `(optional {...})` candidate data| Retrieves candidate name, party, and vote count.                  |
| `is-voter-registered`     | `election-id: uint`, `voter: principal`              | `bool`                           | Returns whether a voter is registered for the given election.     |
| `has-voted`               | `election-id: uint`, `voter: principal`              | `bool`                           | Returns whether a voter has already cast a ballot.                |
| `get-ballot`              | `election-id: uint`, `voter: principal`              | `(optional {...})` ballot data   | Retrieves a voter's ballot record including hash and block info.  |
| `get-ballot-by-sequence`  | `election-id: uint`, `sequence: uint`                | `(optional {...})` ballot data   | Retrieves a ballot by its sequential audit-trail index.           |
| `get-election-count`      | none                                                 | `uint`                           | Returns the total number of elections created.                    |
| `get-total-ballots-cast`  | none                                                 | `uint`                           | Returns the total ballots cast across all elections.              |
| `verify-ballot`           | `election-id: uint`, `voter: principal`, `expected-hash: (buff 32)` | `(ok bool)` or error  | Compares a provided hash against the on-chain ballot hash.        |
| `is-administrator`        | `account: principal`                                 | `bool`                           | Returns whether a principal has administrator privileges.         |
| `get-candidate-votes`     | `election-id: uint`, `candidate-id: uint`            | `(ok uint)` or error             | Returns the current vote count for a specific candidate.          |
| `get-election-status`     | `election-id: uint`                                  | `(ok uint)` or error             | Returns the numeric status code of an election.                   |

---

## Error Codes

| Code   | Constant                    | Meaning                                                |
|--------|-----------------------------|--------------------------------------------------------|
| `u1000`| `ERR-NOT-AUTHORIZED`        | Caller lacks required permissions.                     |
| `u1001`| `ERR-ELECTION-NOT-FOUND`    | No election exists with the given ID.                  |
| `u1002`| `ERR-ELECTION-NOT-ACTIVE`   | Election is not in the required status for the action. |
| `u1003`| `ERR-ALREADY-VOTED`         | Voter has already cast a ballot in this election.      |
| `u1004`| `ERR-INVALID-CANDIDATE`     | Candidate ID does not exist in the election.           |
| `u1005`| `ERR-VOTER-NOT-REGISTERED`  | Voter is not registered for the election.              |
| `u1006`| `ERR-ELECTION-ALREADY-EXISTS`| Reserved. Currently unused in logic.                  |
| `u1007`| `ERR-ELECTION-ENDED`        | Election voting window has closed.                     |
| `u1008`| `ERR-ELECTION-NOT-ENDED`    | Election has not yet ended (required for certification).|
| `u1009`| `ERR-ALREADY-REGISTERED`    | Voter is already registered for the election.          |
| `u1010`| `ERR-INVALID-PARAMS`        | Input parameters are invalid (e.g. bad block range).   |
| `u1011`| `ERR-MAX-CANDIDATES`        | Election has reached the 10-candidate limit.           |

---

## Data Maps and Storage

| Map                  | Key                                         | Value                                              | Purpose                                 |
|----------------------|---------------------------------------------|----------------------------------------------------|-----------------------------------------|
| `elections`          | `{ election-id: uint }`                     | title, type, status, creator, heights, counts      | Election metadata registry              |
| `candidates`         | `{ election-id: uint, candidate-id: uint }` | name, party, vote-count                            | Candidate registry per election         |
| `registered-voters`  | `{ election-id: uint, voter: principal }`   | registered-at                                      | Voter eligibility per election          |
| `ballots`            | `{ election-id: uint, voter: principal }`   | candidate-id, ballot-hash, cast-at, block-recorded | Immutable ballot record per voter       |
| `ballot-sequence`    | `{ election-id: uint, sequence: uint }`     | voter, ballot-hash, cast-at                        | Ordered audit trail of all ballots      |
| `administrators`     | `{ admin: principal }`                      | authorized                                         | Admin access control list               |

---

## Installation

### Prerequisites

- [Clarinet](https://github.com/hirosystems/clarinet) v2.0 or later
- [Stacks CLI](https://docs.stacks.co/) (for mainnet/testnet deployment)
- Node.js 18+ (optional, for integration tests)

### Setup

1. Install Clarinet:

```bash
curl -L https://github.com/hirosystems/clarinet/releases/latest/download/clarinet-linux-x64.tar.gz | tar xz
sudo mv clarinet /usr/local/bin/
```

On macOS with Homebrew:

```bash
brew install clarinet
```

2. Create a new Clarinet project (or clone this repository):

```bash
clarinet new demos-ledger
cd demos-ledger
```

3. If starting from scratch, place the contract source at:

```
contracts/demos-ledger.clar
```

4. Register the contract in `Clarinet.toml`:

```toml
[contracts.demos-ledger]
path = "contracts/demos-ledger.clar"
clarity_version = 2
epoch = 2.5
```

5. Validate the contract syntax:

```bash
clarinet check
```

---

## Testing

### Using the Clarinet Console

Launch an interactive REPL with a simulated chain:

```bash
clarinet console
```

Example session:

```clarity
;; Create an election (as deployer / contract owner)
(contract-call? .demos-ledger create-election
  "2026 Presidential Primary"
  "primary"
  u100
  u500)
;; => (ok u1)

;; Add candidates
(contract-call? .demos-ledger add-candidate u1 "Alice Johnson" "Party A")
;; => (ok u1)

(contract-call? .demos-ledger add-candidate u1 "Bob Smith" "Party B")
;; => (ok u2)

;; Activate the election
(contract-call? .demos-ledger activate-election u1)
;; => (ok true)

;; Register a voter
(contract-call? .demos-ledger register-voter u1 'ST1PQHQKV0RJXZFY1DGX8MNSNYVE3VGZJSRTPGZGM)
;; => (ok true)

;; Cast a ballot (switch to voter principal first)
;; ::set_tx_sender ST1PQHQKV0RJXZFY1DGX8MNSNYVE3VGZJSRTPGZGM
(contract-call? .demos-ledger cast-ballot u1 u1
  0x0000000000000000000000000000000000000000000000000000000000000001)
;; => (ok { ballot-hash: 0x00...01, election-id: u1, sequence: u1 })

;; Verify the ballot
(contract-call? .demos-ledger verify-ballot u1
  'ST1PQHQKV0RJXZFY1DGX8MNSNYVE3VGZJSRTPGZGM
  0x0000000000000000000000000000000000000000000000000000000000000001)
;; => (ok true)
```

### Unit Tests

Place test files in the `tests/` directory and run them with:

```bash
clarinet test
```

---

## Deployment

### Testnet Deployment

1. Generate a testnet deployment plan:

```bash
clarinet deployments generate --testnet
```

2. Review and edit the generated plan at `deployments/default.testnet-plan.yaml`.

3. Apply the deployment:

```bash
clarinet deployments apply --testnet
```

4. Note the deployed contract address from the output. The contract will be available at:

```
<YOUR_STX_ADDRESS>.demos-ledger
```

### Mainnet Deployment

1. Generate a mainnet deployment plan:

```bash
clarinet deployments generate --mainnet
```

2. Review the plan carefully. Ensure the deployer address and fee estimates are correct.

3. Apply the deployment (this will broadcast a real transaction):

```bash
clarinet deployments apply --mainnet
```

4. Monitor the transaction on the [Stacks Explorer](https://explorer.stacks.co/) until it confirms.

### Post-Deployment Setup

After the contract is deployed, the deployer is automatically the contract owner. To delegate administration:

```clarity
(contract-call? '<DEPLOYER>.demos-ledger add-administrator '<ADMIN_ADDRESS>)
```

---

## Security Considerations

- **Contract owner is immutable**: The `CONTRACT-OWNER` is set to `tx-sender` at deployment time and cannot be changed. Secure the deployer key accordingly.
- **Admin trust model**: Administrators can create elections, add candidates, register voters, and control election state transitions. Only grant admin rights to trusted parties.
- **Ballot privacy**: While ballot hashes provide tamper evidence, the `candidate-id` is stored in plaintext on-chain. The contract does not implement ballot secrecy -- all vote choices are publicly visible.
- **Block height enforcement**: Voting windows rely on Stacks block heights. Block production timing is not perfectly predictable; plan voting windows with adequate margins.
- **No upgrade mechanism**: The contract has no proxy or upgrade pattern. Once deployed, the logic is immutable. Thoroughly audit before mainnet deployment.
- **Hash verification is off-chain**: The `ballot-hash` field is supplied by the caller. The contract stores it but does not validate its construction. Off-chain systems must define and enforce the hashing scheme.

---

## License

This project is provided as-is for educational and civic technology research purposes.