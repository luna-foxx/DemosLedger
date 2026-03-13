;; title: DemosLedger
;; version: 1.0.0
;; summary: Tamper-evident voting infrastructure for election integrity
;; description: DemosLedger delivers on-chain voting infrastructure for
;;   presidential primaries and general elections. Every ballot is recorded
;;   as an immutable ledger entry with a content hash for tamper detection.

;; ============================================================
;; CONSTANTS
;; ============================================================

;; Contract owner (deployer)
(define-constant CONTRACT-OWNER tx-sender)

;; Error codes
(define-constant ERR-NOT-AUTHORIZED (err u1000))
(define-constant ERR-ELECTION-NOT-FOUND (err u1001))
(define-constant ERR-ELECTION-NOT-ACTIVE (err u1002))
(define-constant ERR-ALREADY-VOTED (err u1003))
(define-constant ERR-INVALID-CANDIDATE (err u1004))
(define-constant ERR-VOTER-NOT-REGISTERED (err u1005))
(define-constant ERR-ELECTION-ALREADY-EXISTS (err u1006))
(define-constant ERR-ELECTION-ENDED (err u1007))
(define-constant ERR-ELECTION-NOT-ENDED (err u1008))
(define-constant ERR-ALREADY-REGISTERED (err u1009))
(define-constant ERR-INVALID-PARAMS (err u1010))
(define-constant ERR-MAX-CANDIDATES (err u1011))

;; Election status constants
(define-constant STATUS-CREATED u0)
(define-constant STATUS-ACTIVE u1)
(define-constant STATUS-ENDED u2)
(define-constant STATUS-CERTIFIED u3)

;; Limits
(define-constant MAX-CANDIDATES u10)

;; ============================================================
;; DATA VARIABLES
;; ============================================================

;; Global election counter
(define-data-var election-counter uint u0)

;; Total ballots cast across all elections
(define-data-var total-ballots-cast uint u0)

;; ============================================================
;; DATA MAPS
;; ============================================================

;; Election registry: stores metadata for each election
(define-map elections
  { election-id: uint }
  {
    title: (string-ascii 80),
    election-type: (string-ascii 20),      ;; "primary" or "general"
    status: uint,                           ;; 0=created, 1=active, 2=ended, 3=certified
    creator: principal,
    start-height: uint,                     ;; block height when voting opens
    end-height: uint,                       ;; block height when voting closes
    candidate-count: uint,
    total-votes: uint,
    created-at: uint
  }
)

;; Candidate registry: stores each candidate in an election
(define-map candidates
  { election-id: uint, candidate-id: uint }
  {
    name: (string-ascii 60),
    party: (string-ascii 30),
    vote-count: uint
  }
)

;; Voter registration per election
(define-map registered-voters
  { election-id: uint, voter: principal }
  { registered-at: uint }
)

;; Ballot ledger: immutable record that a voter cast a ballot
(define-map ballots
  { election-id: uint, voter: principal }
  {
    candidate-id: uint,
    ballot-hash: (buff 32),                ;; SHA-256 hash for tamper evidence
    cast-at: uint,
    block-recorded: uint
  }
)

;; Per-election ballot sequence for audit trail
(define-map ballot-sequence
  { election-id: uint, sequence: uint }
  {
    voter: principal,
    ballot-hash: (buff 32),
    cast-at: uint
  }
)

;; Authorized election administrators
(define-map administrators
  { admin: principal }
  { authorized: bool }
)

;; ============================================================
;; AUTHORIZATION HELPERS (private)
;; ============================================================

(define-private (is-contract-owner)
  (is-eq tx-sender CONTRACT-OWNER)
)

(define-private (is-admin (caller principal))
  (or
    (is-eq caller CONTRACT-OWNER)
    (default-to false (get authorized (map-get? administrators { admin: caller })))
  )
)

;; ============================================================
;; ADMIN FUNCTIONS (public)
;; ============================================================

;; Add an administrator
(define-public (add-administrator (admin principal))
  (begin
    (asserts! (is-contract-owner) ERR-NOT-AUTHORIZED)
    (ok (map-set administrators { admin: admin } { authorized: true }))
  )
)

;; Remove an administrator
(define-public (remove-administrator (admin principal))
  (begin
    (asserts! (is-contract-owner) ERR-NOT-AUTHORIZED)
    (ok (map-set administrators { admin: admin } { authorized: false }))
  )
)

;; ============================================================
;; ELECTION MANAGEMENT (public)
;; ============================================================

;; Create a new election
(define-public (create-election
    (title (string-ascii 80))
    (election-type (string-ascii 20))
    (start-height uint)
    (end-height uint)
  )
  (let
    (
      (new-id (+ (var-get election-counter) u1))
    )
    ;; Only admins can create elections
    (asserts! (is-admin tx-sender) ERR-NOT-AUTHORIZED)
    ;; end must be after start
    (asserts! (> end-height start-height) ERR-INVALID-PARAMS)

    (map-set elections
      { election-id: new-id }
      {
        title: title,
        election-type: election-type,
        status: STATUS-CREATED,
        creator: tx-sender,
        start-height: start-height,
        end-height: end-height,
        candidate-count: u0,
        total-votes: u0,
        created-at: stacks-block-height
      }
    )
    (var-set election-counter new-id)
    (ok new-id)
  )
)

;; Add a candidate to an election (only before it is active)
(define-public (add-candidate
    (election-id uint)
    (name (string-ascii 60))
    (party (string-ascii 30))
  )
  (let
    (
      (election (unwrap! (map-get? elections { election-id: election-id }) ERR-ELECTION-NOT-FOUND))
      (current-count (get candidate-count election))
      (new-candidate-id (+ current-count u1))
    )
    (asserts! (is-admin tx-sender) ERR-NOT-AUTHORIZED)
    (asserts! (is-eq (get status election) STATUS-CREATED) ERR-ELECTION-NOT-ACTIVE)
    (asserts! (< current-count MAX-CANDIDATES) ERR-MAX-CANDIDATES)

    (map-set candidates
      { election-id: election-id, candidate-id: new-candidate-id }
      { name: name, party: party, vote-count: u0 }
    )
    ;; Update candidate count
    (map-set elections
      { election-id: election-id }
      (merge election { candidate-count: new-candidate-id })
    )
    (ok new-candidate-id)
  )
)

;; Activate an election (open for voting)
(define-public (activate-election (election-id uint))
  (let
    (
      (election (unwrap! (map-get? elections { election-id: election-id }) ERR-ELECTION-NOT-FOUND))
    )
    (asserts! (is-admin tx-sender) ERR-NOT-AUTHORIZED)
    (asserts! (is-eq (get status election) STATUS-CREATED) ERR-ELECTION-NOT-ACTIVE)
    (asserts! (> (get candidate-count election) u0) ERR-INVALID-PARAMS)

    (map-set elections
      { election-id: election-id }
      (merge election { status: STATUS-ACTIVE })
    )
    (ok true)
  )
)

;; End an election (close voting)
(define-public (end-election (election-id uint))
  (let
    (
      (election (unwrap! (map-get? elections { election-id: election-id }) ERR-ELECTION-NOT-FOUND))
    )
    (asserts! (is-admin tx-sender) ERR-NOT-AUTHORIZED)
    (asserts! (is-eq (get status election) STATUS-ACTIVE) ERR-ELECTION-NOT-ACTIVE)

    (map-set elections
      { election-id: election-id }
      (merge election { status: STATUS-ENDED })
    )
    (ok true)
  )
)

;; Certify final results (immutable after this)
(define-public (certify-election (election-id uint))
  (let
    (
      (election (unwrap! (map-get? elections { election-id: election-id }) ERR-ELECTION-NOT-FOUND))
    )
    (asserts! (is-admin tx-sender) ERR-NOT-AUTHORIZED)
    (asserts! (is-eq (get status election) STATUS-ENDED) ERR-ELECTION-NOT-ENDED)

    (map-set elections
      { election-id: election-id }
      (merge election { status: STATUS-CERTIFIED })
    )
    (ok true)
  )
)

;; ============================================================
;; VOTER REGISTRATION (public)
;; ============================================================

;; Register a voter for a specific election (admin-gated)
(define-public (register-voter (election-id uint) (voter principal))
  (let
    (
      (election (unwrap! (map-get? elections { election-id: election-id }) ERR-ELECTION-NOT-FOUND))
    )
    (asserts! (is-admin tx-sender) ERR-NOT-AUTHORIZED)
    (asserts!
      (or (is-eq (get status election) STATUS-CREATED) (is-eq (get status election) STATUS-ACTIVE))
      ERR-ELECTION-ENDED
    )
    (asserts!
      (is-none (map-get? registered-voters { election-id: election-id, voter: voter }))
      ERR-ALREADY-REGISTERED
    )

    (map-set registered-voters
      { election-id: election-id, voter: voter }
      { registered-at: stacks-block-height }
    )
    (ok true)
  )
)

;; ============================================================
;; VOTING (public)
;; ============================================================

;; Cast a ballot - the core tamper-evident vote recording function
(define-public (cast-ballot
    (election-id uint)
    (candidate-id uint)
    (ballot-hash (buff 32))
  )
  (let
    (
      (election (unwrap! (map-get? elections { election-id: election-id }) ERR-ELECTION-NOT-FOUND))
      (candidate (unwrap! (map-get? candidates { election-id: election-id, candidate-id: candidate-id }) ERR-INVALID-CANDIDATE))
      (current-votes (get total-votes election))
      (new-sequence (+ current-votes u1))
    )
    ;; Election must be active
    (asserts! (is-eq (get status election) STATUS-ACTIVE) ERR-ELECTION-NOT-ACTIVE)
    ;; Block height must be within the election window
    (asserts! (>= stacks-block-height (get start-height election)) ERR-ELECTION-NOT-ACTIVE)
    (asserts! (<= stacks-block-height (get end-height election)) ERR-ELECTION-ENDED)
    ;; Voter must be registered
    (asserts!
      (is-some (map-get? registered-voters { election-id: election-id, voter: tx-sender }))
      ERR-VOTER-NOT-REGISTERED
    )
    ;; Voter must not have already voted
    (asserts!
      (is-none (map-get? ballots { election-id: election-id, voter: tx-sender }))
      ERR-ALREADY-VOTED
    )

    ;; Record the ballot
    (map-set ballots
      { election-id: election-id, voter: tx-sender }
      {
        candidate-id: candidate-id,
        ballot-hash: ballot-hash,
        cast-at: stacks-block-height,
        block-recorded: stacks-block-height
      }
    )

    ;; Record in sequential audit trail
    (map-set ballot-sequence
      { election-id: election-id, sequence: new-sequence }
      {
        voter: tx-sender,
        ballot-hash: ballot-hash,
        cast-at: stacks-block-height
      }
    )

    ;; Increment candidate vote count
    (map-set candidates
      { election-id: election-id, candidate-id: candidate-id }
      (merge candidate { vote-count: (+ (get vote-count candidate) u1) })
    )

    ;; Update election total votes
    (map-set elections
      { election-id: election-id }
      (merge election { total-votes: new-sequence })
    )

    ;; Update global ballot counter
    (var-set total-ballots-cast (+ (var-get total-ballots-cast) u1))

    (ok {
      election-id: election-id,
      sequence: new-sequence,
      ballot-hash: ballot-hash
    })
  )
)

;; ============================================================
;; READ-ONLY FUNCTIONS
;; ============================================================

;; Get election details
(define-read-only (get-election (election-id uint))
  (map-get? elections { election-id: election-id })
)

;; Get candidate details
(define-read-only (get-candidate (election-id uint) (candidate-id uint))
  (map-get? candidates { election-id: election-id, candidate-id: candidate-id })
)

;; Check if a voter is registered for an election
(define-read-only (is-voter-registered (election-id uint) (voter principal))
  (is-some (map-get? registered-voters { election-id: election-id, voter: voter }))
)

;; Check if a voter has already voted in an election
(define-read-only (has-voted (election-id uint) (voter principal))
  (is-some (map-get? ballots { election-id: election-id, voter: voter }))
)

;; Get a voter's ballot record (for tamper verification)
(define-read-only (get-ballot (election-id uint) (voter principal))
  (map-get? ballots { election-id: election-id, voter: voter })
)

;; Get a ballot by its sequence number (audit trail)
(define-read-only (get-ballot-by-sequence (election-id uint) (sequence uint))
  (map-get? ballot-sequence { election-id: election-id, sequence: sequence })
)

;; Get total number of elections created
(define-read-only (get-election-count)
  (var-get election-counter)
)

;; Get total ballots cast across all elections
(define-read-only (get-total-ballots-cast)
  (var-get total-ballots-cast)
)

;; Verify a ballot hash matches the on-chain record (tamper evidence)
(define-read-only (verify-ballot (election-id uint) (voter principal) (expected-hash (buff 32)))
  (match (map-get? ballots { election-id: election-id, voter: voter })
    ballot (ok (is-eq (get ballot-hash ballot) expected-hash))
    ERR-ELECTION-NOT-FOUND
  )
)

;; Check if a principal is an administrator
(define-read-only (is-administrator (account principal))
  (is-admin account)
)

;; Get candidate vote count
(define-read-only (get-candidate-votes (election-id uint) (candidate-id uint))
  (match (map-get? candidates { election-id: election-id, candidate-id: candidate-id })
    candidate (ok (get vote-count candidate))
    ERR-INVALID-CANDIDATE
  )
)

;; Get election status
(define-read-only (get-election-status (election-id uint))
  (match (map-get? elections { election-id: election-id })
    election (ok (get status election))
    ERR-ELECTION-NOT-FOUND
  )
)
