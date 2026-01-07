;; Rural Road Maintenance Fund Contract
;; Manages community contributions, proposals, voting, and fund disbursement for road repairs

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-not-registered (err u101))
(define-constant err-already-registered (err u102))
(define-constant err-insufficient-funds (err u103))
(define-constant err-invalid-amount (err u104))
(define-constant err-proposal-not-found (err u105))
(define-constant err-voting-closed (err u106))
(define-constant err-voting-active (err u107))
(define-constant err-already-voted (err u108))
(define-constant err-proposal-not-approved (err u109))
(define-constant err-proposal-not-executed (err u110))
(define-constant err-milestone-already-paid (err u111))
(define-constant err-unauthorized (err u112))
(define-constant err-invalid-proposal (err u113))
(define-constant err-quorum-not-met (err u114))

(define-constant min-contribution u1000000) ;; 1 STX minimum
(define-constant voting-period u1440) ;; blocks (~10 days)
(define-constant quorum-percentage u30) ;; 30% of total voting power

;; Data Variables
(define-data-var total-fund-balance uint u0)
(define-data-var total-contributions uint u0)
(define-data-var proposal-counter uint u0)
(define-data-var total-voting-power uint u0)

;; Data Maps
(define-map villagers
  principal
  {
    registered: bool,
    total-contributed: uint,
    voting-power: uint,
    proposals-submitted: uint,
    votes-cast: uint
  }
)

(define-map proposals
  uint
  {
    proposer: principal,
    title: (string-ascii 100),
    description: (string-ascii 500),
    location: (string-ascii 200),
    requested-amount: uint,
    votes-for: uint,
    votes-against: uint,
    voting-ends: uint,
    status: (string-ascii 20),
    executed: bool,
    milestone-paid: bool,
    submission-block: uint
  }
)

(define-map votes
  { proposal-id: uint, voter: principal }
  { vote-weight: uint, support: bool }
)

(define-map contributions
  { contributor: principal, proposal-id: uint }
  { amount: uint, refunded: bool }
)

;; Private Functions

(define-private (calculate-voting-power (amount uint))
  amount
)

(define-private (check-quorum (proposal-id uint))
  (let
    (
      (proposal (unwrap! (map-get? proposals proposal-id) false))
      (total-votes (+ (get votes-for proposal) (get votes-against proposal)))
      (required-votes (/ (* (var-get total-voting-power) quorum-percentage) u100))
    )
    (>= total-votes required-votes)
  )
)

(define-private (is-proposal-approved (proposal-id uint))
  (let
    (
      (proposal (unwrap! (map-get? proposals proposal-id) false))
    )
    (and
      (> (get votes-for proposal) (get votes-against proposal))
      (check-quorum proposal-id)
    )
  )
)

;; Public Functions

(define-public (register-villager)
  (let
    (
      (caller tx-sender)
      (existing (map-get? villagers caller))
    )
    (asserts! (is-none existing) err-already-registered)
    (ok (map-set villagers caller
      {
        registered: true,
        total-contributed: u0,
        voting-power: u0,
        proposals-submitted: u0,
        votes-cast: u0
      }
    ))
  )
)

(define-public (contribute-funds (amount uint))
  (let
    (
      (caller tx-sender)
      (villager (unwrap! (map-get? villagers caller) err-not-registered))
      (new-voting-power (calculate-voting-power amount))
    )
    (asserts! (>= amount min-contribution) err-invalid-amount)
    (try! (stx-transfer? amount caller (as-contract tx-sender)))
    (var-set total-fund-balance (+ (var-get total-fund-balance) amount))
    (var-set total-contributions (+ (var-get total-contributions) amount))
    (var-set total-voting-power (+ (var-get total-voting-power) new-voting-power))
    (ok (map-set villagers caller
      (merge villager
        {
          total-contributed: (+ (get total-contributed villager) amount),
          voting-power: (+ (get voting-power villager) new-voting-power)
        }
      )
    ))
  )
)

(define-public (submit-proposal
  (title (string-ascii 100))
  (description (string-ascii 500))
  (location (string-ascii 200))
  (requested-amount uint)
)
  (let
    (
      (caller tx-sender)
      (villager (unwrap! (map-get? villagers caller) err-not-registered))
      (new-proposal-id (+ (var-get proposal-counter) u1))
      (current-block stacks-block-height)
    )
    (asserts! (> requested-amount u0) err-invalid-amount)
    (asserts! (<= requested-amount (var-get total-fund-balance)) err-insufficient-funds)
    (var-set proposal-counter new-proposal-id)
    (map-set proposals new-proposal-id
      {
        proposer: caller,
        title: title,
        description: description,
        location: location,
        requested-amount: requested-amount,
        votes-for: u0,
        votes-against: u0,
        voting-ends: (+ current-block voting-period),
        status: "voting",
        executed: false,
        milestone-paid: false,
        submission-block: current-block
      }
    )
    (ok (map-set villagers caller
      (merge villager
        { proposals-submitted: (+ (get proposals-submitted villager) u1) }
      )
    ))
  )
)

(define-public (vote-on-proposal (proposal-id uint) (support bool))
  (let
    (
      (caller tx-sender)
      (villager (unwrap! (map-get? villagers caller) err-not-registered))
      (proposal (unwrap! (map-get? proposals proposal-id) err-proposal-not-found))
      (existing-vote (map-get? votes { proposal-id: proposal-id, voter: caller }))
      (vote-weight (get voting-power villager))
    )
    (asserts! (is-none existing-vote) err-already-voted)
    (asserts! (> vote-weight u0) err-invalid-amount)
    (asserts! (<= stacks-block-height (get voting-ends proposal)) err-voting-closed)
    (asserts! (is-eq (get status proposal) "voting") err-voting-closed)
    (map-set votes
      { proposal-id: proposal-id, voter: caller }
      { vote-weight: vote-weight, support: support }
    )
    (map-set proposals proposal-id
      (merge proposal
        {
          votes-for: (if support
            (+ (get votes-for proposal) vote-weight)
            (get votes-for proposal)
          ),
          votes-against: (if support
            (get votes-against proposal)
            (+ (get votes-against proposal) vote-weight)
          )
        }
      )
    )
    (ok (map-set villagers caller
      (merge villager
        { votes-cast: (+ (get votes-cast villager) u1) }
      )
    ))
  )
)

(define-public (finalize-proposal (proposal-id uint))
  (let
    (
      (proposal (unwrap! (map-get? proposals proposal-id) err-proposal-not-found))
      (approved (is-proposal-approved proposal-id))
    )
    (asserts! (> stacks-block-height (get voting-ends proposal)) err-voting-active)
    (asserts! (is-eq (get status proposal) "voting") err-voting-closed)
    (ok (map-set proposals proposal-id
      (merge proposal
        {
          status: (if approved "approved" "rejected")
        }
      )
    ))
  )
)

(define-public (execute-proposal (proposal-id uint))
  (let
    (
      (caller tx-sender)
      (proposal (unwrap! (map-get? proposals proposal-id) err-proposal-not-found))
    )
    (asserts! (is-eq caller (get proposer proposal)) err-unauthorized)
    (asserts! (is-eq (get status proposal) "approved") err-proposal-not-approved)
    (asserts! (not (get executed proposal)) err-proposal-not-approved)
    (asserts! (>= (var-get total-fund-balance) (get requested-amount proposal)) err-insufficient-funds)
    (ok (map-set proposals proposal-id
      (merge proposal
        {
          executed: true,
          status: "in-progress"
        }
      )
    ))
  )
)

(define-public (release-milestone-payment (proposal-id uint))
  (let
    (
      (caller tx-sender)
      (proposal (unwrap! (map-get? proposals proposal-id) err-proposal-not-found))
      (payment-amount (get requested-amount proposal))
    )
    (asserts! (is-eq caller contract-owner) err-owner-only)
    (asserts! (get executed proposal) err-proposal-not-executed)
    (asserts! (not (get milestone-paid proposal)) err-milestone-already-paid)
    (asserts! (>= (var-get total-fund-balance) payment-amount) err-insufficient-funds)
    (try! (as-contract (stx-transfer? payment-amount tx-sender (get proposer proposal))))
    (var-set total-fund-balance (- (var-get total-fund-balance) payment-amount))
    (ok (map-set proposals proposal-id
      (merge proposal
        {
          milestone-paid: true,
          status: "completed"
        }
      )
    ))
  )
)

(define-public (withdraw-unused-contribution (proposal-id uint) (amount uint))
  (let
    (
      (caller tx-sender)
      (proposal (unwrap! (map-get? proposals proposal-id) err-proposal-not-found))
      (contribution (map-get? contributions { contributor: caller, proposal-id: proposal-id }))
    )
    (asserts! (is-eq (get status proposal) "rejected") err-invalid-proposal)
    (asserts! (is-some contribution) err-not-registered)
    (asserts! (not (get refunded (unwrap-panic contribution))) err-invalid-proposal)
    (try! (as-contract (stx-transfer? amount tx-sender caller)))
    (ok (map-set contributions
      { contributor: caller, proposal-id: proposal-id }
      (merge (unwrap-panic contribution) { refunded: true })
    ))
  )
)

(define-public (emergency-withdraw (amount uint) (recipient principal))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (asserts! (<= amount (var-get total-fund-balance)) err-insufficient-funds)
    (try! (as-contract (stx-transfer? amount tx-sender recipient)))
    (var-set total-fund-balance (- (var-get total-fund-balance) amount))
    (ok true)
  )
)

;; Read-Only Functions

(define-read-only (get-fund-balance)
  (ok (var-get total-fund-balance))
)

(define-read-only (get-total-contributions)
  (ok (var-get total-contributions))
)

(define-read-only (get-villager-info (villager principal))
  (ok (map-get? villagers villager))
)

(define-read-only (get-proposal-details (proposal-id uint))
  (ok (map-get? proposals proposal-id))
)

(define-read-only (get-vote-info (proposal-id uint) (voter principal))
  (ok (map-get? votes { proposal-id: proposal-id, voter: voter }))
)

(define-read-only (get-vote-results (proposal-id uint))
  (match (map-get? proposals proposal-id)
    proposal
    (ok {
      votes-for: (get votes-for proposal),
      votes-against: (get votes-against proposal),
      status: (get status proposal),
      quorum-met: (check-quorum proposal-id)
    })
    err-proposal-not-found
  )
)

(define-read-only (get-total-voting-power)
  (ok (var-get total-voting-power))
)

(define-read-only (get-proposal-count)
  (ok (var-get proposal-counter))
)

(define-read-only (has-voted (proposal-id uint) (voter principal))
  (ok (is-some (map-get? votes { proposal-id: proposal-id, voter: voter })))
)

(define-read-only (get-contribution-info (contributor principal) (proposal-id uint))
  (ok (map-get? contributions { contributor: contributor, proposal-id: proposal-id }))
)

(define-read-only (is-villager-registered (villager principal))
  (match (map-get? villagers villager)
    villager-data (ok (get registered villager-data))
    (ok false)
  )
)

;; title: maintenance-fund
;; version:
;; summary:
;; description:

;; traits
;;

;; token definitions
;;

;; constants
;;

;; data vars
;;

;; data maps
;;

;; public functions
;;

;; read only functions
;;

;; private functions
;;

