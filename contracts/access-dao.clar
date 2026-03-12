;; AccessDAO - Blockchain Disability Fund DAO
;; A transparent welfare allocation system for disability support

;; Constants
(define-constant CONTRACT-OWNER tx-sender)
(define-constant ERR-NOT-AUTHORIZED (err u100))
(define-constant ERR-PROPOSAL-NOT-FOUND (err u101))
(define-constant ERR-PROPOSAL-ALREADY-EXECUTED (err u102))
(define-constant ERR-PROPOSAL-ALREADY-VOTED (err u103))
(define-constant ERR-VOTING-PERIOD-ENDED (err u104))
(define-constant ERR-VOTING-PERIOD-ACTIVE (err u105))
(define-constant ERR-INSUFFICIENT-FUNDS (err u106))
(define-constant ERR-MEMBER-NOT-FOUND (err u107))
(define-constant ERR-MEMBER-ALREADY-EXISTS (err u108))
(define-constant ERR-INVALID-AMOUNT (err u109))
(define-constant ERR-PROPOSAL-REJECTED (err u110))
(define-constant ERR-MINIMUM-VOTING-POWER (err u111))

;; Voting period in blocks (approximately 7 days)
(define-constant VOTING-PERIOD u1008)
(define-constant MINIMUM-VOTING-POWER u1)
(define-constant QUORUM-THRESHOLD u60) ;; 60% quorum required

;; Data Variables
(define-data-var dao-initialized bool false)
(define-data-var treasury-balance uint u0)
(define-data-var next-proposal-id uint u1)
(define-data-var total-members uint u0)
(define-data-var dao-admin principal CONTRACT-OWNER)

;; Data Maps
(define-map members
    { address: principal }
    {
        voting-power: uint,
        reputation: uint,
        joined-at: uint,
        is-active: bool,
        is-verified: bool
    }
)

(define-map proposals
    { proposal-id: uint }
    {
        proposer: principal,
        amount: uint,
        recipient: principal,
        description: (string-ascii 256),
        created-at: uint,
        voting-ends-at: uint,
        yes-votes: uint,
        no-votes: uint,
        total-votes: uint,
        is-executed: bool,
        is-approved: bool
    }
)

(define-map proposal-votes
    { proposal-id: uint, voter: principal }
    {
        vote: bool,
        voting-power: uint,
        voted-at: uint
    }
)

(define-map allocations
    { allocation-id: uint }
    {
        proposal-id: uint,
        recipient: principal,
        amount: uint,
        allocated-at: uint,
        reason: (string-ascii 256)
    }
)

(define-data-var next-allocation-id uint u1)

;; Initialize DAO
(define-public (initialize-dao)
    (begin
        (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-NOT-AUTHORIZED)
        (asserts! (not (var-get dao-initialized)) ERR-NOT-AUTHORIZED)
        (var-set dao-initialized true)
        ;; Add contract owner as first member
        (map-set members
            { address: CONTRACT-OWNER }
            {
                voting-power: u100,
                reputation: u100,
                joined-at: stacks-block-height,
                is-active: true,
                is-verified: true
            }
        )
        (var-set total-members u1)
        (ok "DAO initialized successfully")
    )
)

;; Add new member to DAO
(define-public (add-member (new-member principal) (initial-voting-power uint))
    (begin
        (asserts! (var-get dao-initialized) ERR-NOT-AUTHORIZED)
        (asserts! (is-dao-admin) ERR-NOT-AUTHORIZED)
        (asserts! (is-none (map-get? members { address: new-member })) ERR-MEMBER-ALREADY-EXISTS)
        (asserts! (> initial-voting-power u0) ERR-INVALID-AMOUNT)
        
        (map-set members
            { address: new-member }
            {
                voting-power: initial-voting-power,
                reputation: u50, ;; Starting reputation
                joined-at: stacks-block-height,
                is-active: true,
                is-verified: false ;; Requires verification
            }
        )
        (var-set total-members (+ (var-get total-members) u1))
        (ok "Member added successfully")
    )
)

;; Verify member (admin function)
(define-public (verify-member (member principal))
    (begin
        (asserts! (is-dao-admin) ERR-NOT-AUTHORIZED)
        (match (map-get? members { address: member })
            member-data
            (begin
                (map-set members
                    { address: member }
                    (merge member-data { is-verified: true })
                )
                (ok "Member verified successfully")
            )
            ERR-MEMBER-NOT-FOUND
        )
    )
)

;; Update member status
(define-public (update-member-status (member principal) (is-active bool))
    (begin
        (asserts! (is-dao-admin) ERR-NOT-AUTHORIZED)
        (match (map-get? members { address: member })
            member-data
            (begin
                (map-set members
                    { address: member }
                    (merge member-data { is-active: is-active })
                )
                (ok "Member status updated")
            )
            ERR-MEMBER-NOT-FOUND
        )
    )
)

;; Deposit funds to DAO treasury
(define-public (deposit-funds (amount uint))
    (begin
        (asserts! (var-get dao-initialized) ERR-NOT-AUTHORIZED)
        (asserts! (> amount u0) ERR-INVALID-AMOUNT)
        (try! (stx-transfer? amount tx-sender (as-contract tx-sender)))
        (var-set treasury-balance (+ (var-get treasury-balance) amount))
        (ok amount)
    )
)

;; Create proposal for fund allocation
(define-public (create-proposal (amount uint) (recipient principal) (description (string-ascii 256)))
    (let
        (
            (proposal-id (var-get next-proposal-id))
            (member-info (unwrap! (map-get? members { address: tx-sender }) ERR-MEMBER-NOT-FOUND))
        )
        (asserts! (var-get dao-initialized) ERR-NOT-AUTHORIZED)
        (asserts! (get is-verified member-info) ERR-NOT-AUTHORIZED)
        (asserts! (get is-active member-info) ERR-NOT-AUTHORIZED)
        (asserts! (>= (get voting-power member-info) MINIMUM-VOTING-POWER) ERR-MINIMUM-VOTING-POWER)
        (asserts! (> amount u0) ERR-INVALID-AMOUNT)
        (asserts! (<= amount (var-get treasury-balance)) ERR-INSUFFICIENT-FUNDS)
        
        (map-set proposals
            { proposal-id: proposal-id }
            {
                proposer: tx-sender,
                amount: amount,
                recipient: recipient,
                description: description,
                created-at: stacks-block-height,
                voting-ends-at: (+ stacks-block-height VOTING-PERIOD),
                yes-votes: u0,
                no-votes: u0,
                total-votes: u0,
                is-executed: false,
                is-approved: false
            }
        )
        
        (var-set next-proposal-id (+ proposal-id u1))
        (ok proposal-id)
    )
)

;; Vote on proposal
(define-public (vote-on-proposal (proposal-id uint) (vote bool))
    (let
        (
            (proposal (unwrap! (map-get? proposals { proposal-id: proposal-id }) ERR-PROPOSAL-NOT-FOUND))
            (member-info (unwrap! (map-get? members { address: tx-sender }) ERR-MEMBER-NOT-FOUND))
            (voting-power (get voting-power member-info))
        )
        (asserts! (get is-verified member-info) ERR-NOT-AUTHORIZED)
        (asserts! (get is-active member-info) ERR-NOT-AUTHORIZED)
        (asserts! (<= stacks-block-height (get voting-ends-at proposal)) ERR-VOTING-PERIOD-ENDED)
        (asserts! (is-none (map-get? proposal-votes { proposal-id: proposal-id, voter: tx-sender })) ERR-PROPOSAL-ALREADY-VOTED)
        
        ;; Record vote
        (map-set proposal-votes
            { proposal-id: proposal-id, voter: tx-sender }
            {
                vote: vote,
                voting-power: voting-power,
                voted-at: stacks-block-height
            }
        )
        
        ;; Update proposal vote counts
        (map-set proposals
            { proposal-id: proposal-id }
            (merge proposal
                {
                    yes-votes: (if vote (+ (get yes-votes proposal) voting-power) (get yes-votes proposal)),
                    no-votes: (if vote (get no-votes proposal) (+ (get no-votes proposal) voting-power)),
                    total-votes: (+ (get total-votes proposal) voting-power)
                }
            )
        )
        
        (ok "Vote cast successfully")
    )
)

;; Execute approved proposal
(define-public (execute-proposal (proposal-id uint))
    (let
        (
            (proposal (unwrap! (map-get? proposals { proposal-id: proposal-id }) ERR-PROPOSAL-NOT-FOUND))
            (total-voting-power (get-total-voting-power))
            (quorum-met (>= (* (get total-votes proposal) u100) (* total-voting-power QUORUM-THRESHOLD)))
            (proposal-approved (> (get yes-votes proposal) (get no-votes proposal)))
        )
        (asserts! (> stacks-block-height (get voting-ends-at proposal)) ERR-VOTING-PERIOD-ACTIVE)
        (asserts! (not (get is-executed proposal)) ERR-PROPOSAL-ALREADY-EXECUTED)
        (asserts! quorum-met ERR-PROPOSAL-REJECTED)
        (asserts! proposal-approved ERR-PROPOSAL-REJECTED)
        (asserts! (<= (get amount proposal) (var-get treasury-balance)) ERR-INSUFFICIENT-FUNDS)
        
        ;; Execute the proposal
        (try! (as-contract (stx-transfer? (get amount proposal) tx-sender (get recipient proposal))))
        (var-set treasury-balance (- (var-get treasury-balance) (get amount proposal)))
        
        ;; Mark proposal as executed and approved
        (map-set proposals
            { proposal-id: proposal-id }
            (merge proposal { is-executed: true, is-approved: true })
        )
        
        ;; Record allocation
        (let ((allocation-id (var-get next-allocation-id)))
            (map-set allocations
                { allocation-id: allocation-id }
                {
                    proposal-id: proposal-id,
                    recipient: (get recipient proposal),
                    amount: (get amount proposal),
                    allocated-at: stacks-block-height,
                    reason: (get description proposal)
                }
            )
            (var-set next-allocation-id (+ allocation-id u1))
        )
        
        (ok "Proposal executed successfully")
    )
)

;; Emergency withdrawal (admin only)
(define-public (emergency-withdraw (amount uint) (recipient principal))
    (begin
        (asserts! (is-dao-admin) ERR-NOT-AUTHORIZED)
        (asserts! (<= amount (var-get treasury-balance)) ERR-INSUFFICIENT-FUNDS)
        (try! (as-contract (stx-transfer? amount tx-sender recipient)))
        (var-set treasury-balance (- (var-get treasury-balance) amount))
        (ok "Emergency withdrawal completed")
    )
)

;; Read-only functions
(define-read-only (get-treasury-balance)
    (var-get treasury-balance)
)

(define-read-only (get-member-info (address principal))
    (map-get? members { address: address })
)

(define-read-only (get-proposal-details (proposal-id uint))
    (map-get? proposals { proposal-id: proposal-id })
)

(define-read-only (get-proposal-vote (proposal-id uint) (voter principal))
    (map-get? proposal-votes { proposal-id: proposal-id, voter: voter })
)

(define-read-only (get-allocation-details (allocation-id uint))
    (map-get? allocations { allocation-id: allocation-id })
)

(define-read-only (get-voting-power (address principal))
    (match (map-get? members { address: address })
        member-data (ok (get voting-power member-data))
        (err u0)
    )
)

(define-read-only (is-proposal-active (proposal-id uint))
    (match (map-get? proposals { proposal-id: proposal-id })
        proposal (<= stacks-block-height (get voting-ends-at proposal))
        false
    )
)

(define-read-only (get-dao-stats)
    {
        treasury-balance: (var-get treasury-balance),
        total-members: (var-get total-members),
        next-proposal-id: (var-get next-proposal-id),
        next-allocation-id: (var-get next-allocation-id),
        is-initialized: (var-get dao-initialized)
    }
)

(define-read-only (has-voted (proposal-id uint) (voter principal))
    (is-some (map-get? proposal-votes { proposal-id: proposal-id, voter: voter }))
)

;; Private functions
(define-private (is-dao-admin)
    (is-eq tx-sender (var-get dao-admin))
)

(define-private (get-total-voting-power)
    (fold calculate-total-voting-power (list CONTRACT-OWNER) u0)
)

(define-private (calculate-total-voting-power (member principal) (total uint))
    (match (map-get? members { address: member })
        member-data 
        (if (and (get is-active member-data) (get is-verified member-data))
            (+ total (get voting-power member-data))
            total
        )
        total
    )
)

;; title: access-dao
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

