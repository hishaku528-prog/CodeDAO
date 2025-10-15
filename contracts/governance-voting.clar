;; CodeDAO Governance Voting Contract
;; Handles DAO member management, proposal creation, and democratic voting mechanisms

;; Constants
(define-constant CONTRACT-OWNER tx-sender)
(define-constant ERR-UNAUTHORIZED (err u4001))
(define-constant ERR-PROPOSAL-NOT-FOUND (err u4002))
(define-constant ERR-ALREADY-VOTED (err u4003))
(define-constant ERR-VOTING-PERIOD-ENDED (err u4004))
(define-constant ERR-VOTING-PERIOD-ACTIVE (err u4005))
(define-constant ERR-INSUFFICIENT-STAKE (err u4006))
(define-constant ERR-MEMBER-NOT-FOUND (err u4007))
(define-constant ERR-ALREADY-MEMBER (err u4008))
(define-constant ERR-QUORUM-NOT-MET (err u4009))
(define-constant ERR-PROPOSAL-REJECTED (err u4010))
(define-constant ERR-INVALID-PROPOSAL-TYPE (err u4011))
(define-constant ERR-INSUFFICIENT-VOTING-POWER (err u4012))
(define-constant ERR-STAKE-LOCKED (err u4013))

;; Proposal Type Constants
(define-constant PROPOSAL-TYPE-FUNDING u1)
(define-constant PROPOSAL-TYPE-PARAMETER u2)
(define-constant PROPOSAL-TYPE-MEMBERSHIP u3)
(define-constant PROPOSAL-TYPE-TREASURY u4)
(define-constant PROPOSAL-TYPE-UPGRADE u5)

;; Proposal Status Constants
(define-constant PROPOSAL-STATUS-ACTIVE u1)
(define-constant PROPOSAL-STATUS-PASSED u2)
(define-constant PROPOSAL-STATUS-REJECTED u3)
(define-constant PROPOSAL-STATUS-EXPIRED u4)
(define-constant PROPOSAL-STATUS-EXECUTED u5)
(define-constant PROPOSAL-STATUS-CANCELLED u6)

;; Vote Type Constants
(define-constant VOTE-YES u1)
(define-constant VOTE-NO u2)
(define-constant VOTE-ABSTAIN u3)

;; Governance parameters
(define-constant MIN-STAKE-AMOUNT u10000000) ;; 10 STX minimum stake
(define-constant MAX-STAKE-AMOUNT u1000000000) ;; 1000 STX maximum individual stake
(define-constant MIN-PROPOSAL-STAKE u5000000) ;; 5 STX to create proposal
(define-constant VOTING-PERIOD-BLOCKS u2880) ;; ~48 hours voting period
(define-constant QUORUM-PERCENTAGE u20) ;; 20% quorum requirement
(define-constant APPROVAL-THRESHOLD u51) ;; 51% approval threshold
(define-constant MAX-VOTING-POWER u1000) ;; Cap individual voting power
(define-constant STAKE-LOCK-PERIOD u1440) ;; 24 hours lock after voting

;; Data Variables
(define-data-var next-proposal-id uint u1)
(define-data-var total-dao-members uint u0)
(define-data-var total-staked-amount uint u0)
(define-data-var total-voting-power uint u0)
(define-data-var dao-treasury uint u0)
(define-data-var governance-token-supply uint u0)

;; DAO Parameters (can be updated via governance)
(define-data-var current-quorum-percentage uint QUORUM-PERCENTAGE)
(define-data-var current-approval-threshold uint APPROVAL-THRESHOLD)
(define-data-var current-voting-period uint VOTING-PERIOD-BLOCKS)
(define-data-var current-min-stake uint MIN-STAKE-AMOUNT)

;; Data Maps

;; DAO member profiles and stakes
(define-map dao-members principal {
    stake-amount: uint,
    voting-power: uint,
    joined-at: uint,
    last-vote-block: uint,
    total-votes-cast: uint,
    proposals-created: uint,
    is-active: bool,
    reputation-multiplier: uint,
    stake-locked-until: uint
})

;; Governance proposals
(define-map proposals uint {
    proposer: principal,
    title: (string-ascii 128),
    description: (string-ascii 1024),
    proposal-type: uint,
    target-contract: (optional principal),
    execution-data: (optional (string-ascii 512)),
    voting-start: uint,
    voting-end: uint,
    status: uint,
    yes-votes: uint,
    no-votes: uint,
    abstain-votes: uint,
    total-voting-power-cast: uint,
    required-quorum: uint,
    executed-at: (optional uint)
})

;; Individual vote records
(define-map votes {proposal-id: uint, voter: principal} {
    vote-type: uint,
    voting-power-used: uint,
    cast-at: uint,
    reasoning: (optional (string-ascii 256))
})

;; Proposal execution queue
(define-map execution-queue uint {
    proposal-id: uint,
    execution-delay: uint,
    ready-at: uint,
    is-executed: bool
})

;; Member delegation (optional feature for future)
(define-map delegations principal {
    delegate: principal,
    delegated-voting-power: uint,
    delegation-start: uint,
    is-active: bool
})

;; Proposal categories and metadata
(define-map proposal-metadata uint {
    category: (string-ascii 64),
    tags: (list 5 (string-ascii 32)),
    external-url: (optional (string-ascii 256)),
    discussion-thread: (optional (string-ascii 256))
})

;; Helper Functions

;; Calculate voting power based on stake and reputation
(define-private (calculate-voting-power (stake-amount uint) (reputation-multiplier uint))
    (let (
        (base-power (/ stake-amount u1000000)) ;; 1 voting power per STX
        (reputation-bonus (/ (* base-power reputation-multiplier) u100))
        (total-power (+ base-power reputation-bonus))
    )
        (if (> total-power MAX-VOTING-POWER)
            MAX-VOTING-POWER
            total-power
        )
    )
)

;; Check if proposal has met quorum
(define-private (check-quorum (proposal-id uint))
    (let (
        (proposal (unwrap! (map-get? proposals proposal-id) false))
        (total-power-cast (get total-voting-power-cast proposal))
        (required-quorum (get required-quorum proposal))
    )
        (>= total-power-cast required-quorum)
    )
)

;; Check if proposal has passed
(define-private (check-proposal-passed (proposal-id uint))
    (let (
        (proposal (unwrap! (map-get? proposals proposal-id) false))
        (yes-votes (get yes-votes proposal))
        (total-votes (+ (get yes-votes proposal) (get no-votes proposal)))
        (approval-threshold (var-get current-approval-threshold))
    )
        (and 
            (check-quorum proposal-id)
            (>= (* yes-votes u100) (* total-votes approval-threshold))
        )
    )
)

;; Update member voting statistics
(define-private (update-member-voting-stats (member principal))
    (let (
        (member-data (unwrap! (map-get? dao-members member) false))
    )
        (map-set dao-members member 
            (merge member-data {
                last-vote-block: stacks-block-height,
                total-votes-cast: (+ (get total-votes-cast member-data) u1)
            })
        )
        true
    )
)

;; Calculate current quorum requirement
(define-private (calculate-quorum-requirement)
    (let (
        (total-power (var-get total-voting-power))
        (quorum-percentage (var-get current-quorum-percentage))
    )
        (/ (* total-power quorum-percentage) u100)
    )
)

;; Public Functions

;; Join DAO by staking tokens
(define-public (join-dao (stake-amount uint))
    (let (
        (existing-member (map-get? dao-members tx-sender))
    )
        ;; Validate stake amount
        (asserts! (>= stake-amount (var-get current-min-stake)) ERR-INSUFFICIENT-STAKE)
        (asserts! (<= stake-amount MAX-STAKE-AMOUNT) ERR-INSUFFICIENT-STAKE)
        (asserts! (is-none existing-member) ERR-ALREADY-MEMBER)
        
        ;; Transfer stake to contract
        (try! (stx-transfer? stake-amount tx-sender (as-contract tx-sender)))
        
        ;; Calculate voting power
        (let (
            (voting-power (calculate-voting-power stake-amount u100)) ;; Initial reputation multiplier
        )
            ;; Create member record
            (map-set dao-members tx-sender {
                stake-amount: stake-amount,
                voting-power: voting-power,
                joined-at: stacks-block-height,
                last-vote-block: u0,
                total-votes-cast: u0,
                proposals-created: u0,
                is-active: true,
                reputation-multiplier: u100,
                stake-locked-until: u0
            })
            
            ;; Update global stats
            (var-set total-dao-members (+ (var-get total-dao-members) u1))
            (var-set total-staked-amount (+ (var-get total-staked-amount) stake-amount))
            (var-set total-voting-power (+ (var-get total-voting-power) voting-power))
            
            (ok voting-power)
        )
    )
)

;; Add additional stake to increase voting power
(define-public (increase-stake (additional-amount uint))
    (let (
        (member-data (unwrap! (map-get? dao-members tx-sender) ERR-MEMBER-NOT-FOUND))
        (new-stake-amount (+ (get stake-amount member-data) additional-amount))
    )
        (asserts! (<= new-stake-amount MAX-STAKE-AMOUNT) ERR-INSUFFICIENT-STAKE)
        (asserts! (> additional-amount u0) ERR-INSUFFICIENT-STAKE)
        
        ;; Transfer additional stake
        (try! (stx-transfer? additional-amount tx-sender (as-contract tx-sender)))
        
        ;; Recalculate voting power
        (let (
            (new-voting-power (calculate-voting-power new-stake-amount (get reputation-multiplier member-data)))
            (power-increase (- new-voting-power (get voting-power member-data)))
        )
            ;; Update member record
            (map-set dao-members tx-sender 
                (merge member-data {
                    stake-amount: new-stake-amount,
                    voting-power: new-voting-power
                })
            )
            
            ;; Update global stats
            (var-set total-staked-amount (+ (var-get total-staked-amount) additional-amount))
            (var-set total-voting-power (+ (var-get total-voting-power) power-increase))
            
            (ok new-voting-power)
        )
    )
)

;; Create a governance proposal
(define-public (create-proposal
    (title (string-ascii 128))
    (description (string-ascii 1024))
    (proposal-type uint)
    (category (string-ascii 64))
    (external-url (optional (string-ascii 256)))
)
    (let (
        (proposal-id (var-get next-proposal-id))
        (member-data (unwrap! (map-get? dao-members tx-sender) ERR-MEMBER-NOT-FOUND))
        (voting-start stacks-block-height)
        (voting-end (+ stacks-block-height (var-get current-voting-period)))
        (required-quorum (calculate-quorum-requirement))
    )
        ;; Validate proposal type and member status
        (asserts! (<= proposal-type PROPOSAL-TYPE-UPGRADE) ERR-INVALID-PROPOSAL-TYPE)
        (asserts! (get is-active member-data) ERR-UNAUTHORIZED)
        (asserts! (>= (get stake-amount member-data) MIN-PROPOSAL-STAKE) ERR-INSUFFICIENT-STAKE)
        
        ;; Create proposal
        (map-set proposals proposal-id {
            proposer: tx-sender,
            title: title,
            description: description,
            proposal-type: proposal-type,
            target-contract: none,
            execution-data: none,
            voting-start: voting-start,
            voting-end: voting-end,
            status: PROPOSAL-STATUS-ACTIVE,
            yes-votes: u0,
            no-votes: u0,
            abstain-votes: u0,
            total-voting-power-cast: u0,
            required-quorum: required-quorum,
            executed-at: none
        })
        
        ;; Create proposal metadata
        (map-set proposal-metadata proposal-id {
            category: category,
            tags: (list),
            external-url: external-url,
            discussion-thread: none
        })
        
        ;; Update member proposal count
        (map-set dao-members tx-sender 
            (merge member-data {
                proposals-created: (+ (get proposals-created member-data) u1)
            })
        )
        
        ;; Update global state
        (var-set next-proposal-id (+ proposal-id u1))
        
        (ok proposal-id)
    )
)

;; Cast vote on a proposal
(define-public (cast-vote
    (proposal-id uint)
    (vote-type uint)
    (reasoning (optional (string-ascii 256)))
)
    (let (
        (proposal (unwrap! (map-get? proposals proposal-id) ERR-PROPOSAL-NOT-FOUND))
        (member-data (unwrap! (map-get? dao-members tx-sender) ERR-MEMBER-NOT-FOUND))
        (existing-vote (map-get? votes {proposal-id: proposal-id, voter: tx-sender}))
        (voting-power (get voting-power member-data))
    )
        ;; Validate voting conditions
        (asserts! (is-none existing-vote) ERR-ALREADY-VOTED)
        (asserts! (is-eq (get status proposal) PROPOSAL-STATUS-ACTIVE) ERR-VOTING-PERIOD-ENDED)
        (asserts! (<= stacks-block-height (get voting-end proposal)) ERR-VOTING-PERIOD-ENDED)
        (asserts! (and (>= vote-type VOTE-YES) (<= vote-type VOTE-ABSTAIN)) ERR-INVALID-PROPOSAL-TYPE)
        (asserts! (get is-active member-data) ERR-UNAUTHORIZED)
        (asserts! (> voting-power u0) ERR-INSUFFICIENT-VOTING-POWER)
        
        ;; Record the vote
        (map-set votes {proposal-id: proposal-id, voter: tx-sender} {
            vote-type: vote-type,
            voting-power-used: voting-power,
            cast-at: stacks-block-height,
            reasoning: reasoning
        })
        
        ;; Update proposal vote tallies
        (let (
            (updated-proposal
                (if (is-eq vote-type VOTE-YES)
                    (merge proposal {
                        yes-votes: (+ (get yes-votes proposal) voting-power),
                        total-voting-power-cast: (+ (get total-voting-power-cast proposal) voting-power)
                    })
                    (if (is-eq vote-type VOTE-NO)
                        (merge proposal {
                            no-votes: (+ (get no-votes proposal) voting-power),
                            total-voting-power-cast: (+ (get total-voting-power-cast proposal) voting-power)
                        })
                        (merge proposal {
                            abstain-votes: (+ (get abstain-votes proposal) voting-power),
                            total-voting-power-cast: (+ (get total-voting-power-cast proposal) voting-power)
                        })
                    )
                )
            )
        )
            (map-set proposals proposal-id updated-proposal)
        )
        
        ;; Lock member stake temporarily
        (map-set dao-members tx-sender 
            (merge member-data {
                stake-locked-until: (+ stacks-block-height STAKE-LOCK-PERIOD)
            })
        )
        
        ;; Update member voting stats
        (update-member-voting-stats tx-sender)
        
        (ok true)
    )
)

;; Finalize proposal after voting period
(define-public (finalize-proposal (proposal-id uint))
    (let (
        (proposal (unwrap! (map-get? proposals proposal-id) ERR-PROPOSAL-NOT-FOUND))
    )
        ;; Validate proposal can be finalized
        (asserts! (is-eq (get status proposal) PROPOSAL-STATUS-ACTIVE) ERR-VOTING-PERIOD-ACTIVE)
        (asserts! (> stacks-block-height (get voting-end proposal)) ERR-VOTING-PERIOD-ACTIVE)
        
        ;; Determine proposal outcome
        (let (
            (passed (check-proposal-passed proposal-id))
            (quorum-met (check-quorum proposal-id))
            (new-status (if (and passed quorum-met)
                           PROPOSAL-STATUS-PASSED
                           (if quorum-met
                               PROPOSAL-STATUS-REJECTED
                               PROPOSAL-STATUS-EXPIRED
                           )
                       ))
        )
            ;; Update proposal status
            (map-set proposals proposal-id 
                (merge proposal {status: new-status})
            )
            
            ;; If passed, add to execution queue for certain proposal types
            (if (is-eq new-status PROPOSAL-STATUS-PASSED)
                (if (or (is-eq (get proposal-type proposal) PROPOSAL-TYPE-PARAMETER)
                       (is-eq (get proposal-type proposal) PROPOSAL-TYPE-TREASURY))
                    (map-set execution-queue proposal-id {
                        proposal-id: proposal-id,
                        execution-delay: u0, ;; Immediate execution for now
                        ready-at: stacks-block-height,
                        is-executed: false
                    })
                    true
                )
                true
            )
            
            (ok new-status)
        )
    )
)

;; Withdraw stake (with conditions)
(define-public (withdraw-stake (amount uint))
    (let (
        (member-data (unwrap! (map-get? dao-members tx-sender) ERR-MEMBER-NOT-FOUND))
        (current-stake (get stake-amount member-data))
        (min-stake (var-get current-min-stake))
    )
        ;; Validate withdrawal
        (asserts! (> amount u0) ERR-INSUFFICIENT-STAKE)
        (asserts! (>= current-stake amount) ERR-INSUFFICIENT-STAKE)
        (asserts! (>= (- current-stake amount) min-stake) ERR-INSUFFICIENT-STAKE)
        (asserts! (<= stacks-block-height (get stake-locked-until member-data)) ERR-STAKE-LOCKED)
        
        ;; Transfer stake back to member
        (try! (as-contract (stx-transfer? amount tx-sender tx-sender)))
        
        ;; Update member record
        (let (
            (new-stake (- current-stake amount))
            (new-voting-power (calculate-voting-power new-stake (get reputation-multiplier member-data)))
            (power-decrease (- (get voting-power member-data) new-voting-power))
        )
            (map-set dao-members tx-sender 
                (merge member-data {
                    stake-amount: new-stake,
                    voting-power: new-voting-power
                })
            )
            
            ;; Update global stats
            (var-set total-staked-amount (- (var-get total-staked-amount) amount))
            (var-set total-voting-power (- (var-get total-voting-power) power-decrease))
            
            (ok new-voting-power)
        )
    )
)

;; Admin function to update governance parameters
(define-public (update-governance-parameter (parameter (string-ascii 32)) (new-value uint))
    (begin
        ;; For now, allow contract owner (would be DAO governance)
        (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-UNAUTHORIZED)
        
        (if (is-eq parameter "quorum-percentage")
            (var-set current-quorum-percentage new-value)
            (if (is-eq parameter "approval-threshold")
                (var-set current-approval-threshold new-value)
                (if (is-eq parameter "voting-period")
                    (var-set current-voting-period new-value)
                    (if (is-eq parameter "min-stake")
                        (var-set current-min-stake new-value)
                        false
                    )
                )
            )
        )
        
        (ok true)
    )
)

;; Read-only functions

;; Get member information
(define-read-only (get-member-info (member principal))
    (map-get? dao-members member)
)

;; Get proposal details
(define-read-only (get-proposal (proposal-id uint))
    (map-get? proposals proposal-id)
)

;; Get vote details
(define-read-only (get-vote (proposal-id uint) (voter principal))
    (map-get? votes {proposal-id: proposal-id, voter: voter})
)

;; Get proposal metadata
(define-read-only (get-proposal-metadata (proposal-id uint))
    (map-get? proposal-metadata proposal-id)
)

;; Get DAO statistics
(define-read-only (get-dao-stats)
    {
        total-members: (var-get total-dao-members),
        total-staked: (var-get total-staked-amount),
        total-voting-power: (var-get total-voting-power),
        dao-treasury: (var-get dao-treasury)
    }
)

;; Get current governance parameters
(define-read-only (get-governance-parameters)
    {
        quorum-percentage: (var-get current-quorum-percentage),
        approval-threshold: (var-get current-approval-threshold),
        voting-period: (var-get current-voting-period),
        min-stake: (var-get current-min-stake)
    }
)

;; Check if proposal can be executed
(define-read-only (can-execute-proposal (proposal-id uint))
    (match (map-get? proposals proposal-id)
        proposal (is-eq (get status proposal) PROPOSAL-STATUS-PASSED)
        false
    )
)

;; title: governance-voting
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

