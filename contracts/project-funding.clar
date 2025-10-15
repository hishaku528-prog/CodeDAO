;; CodeDAO Project Funding Contract
;; Handles project proposals, funding allocation, and milestone-based payments for open source development

;; Constants
(define-constant CONTRACT-OWNER tx-sender)
(define-constant ERR-UNAUTHORIZED (err u3001))
(define-constant ERR-PROJECT-NOT-FOUND (err u3002))
(define-constant ERR-INVALID-STATUS (err u3003))
(define-constant ERR-INSUFFICIENT-FUNDS (err u3004))
(define-constant ERR-MILESTONE-NOT-FOUND (err u3005))
(define-constant ERR-MILESTONE-ALREADY-COMPLETED (err u3006))
(define-constant ERR-VOTING-NOT-CONCLUDED (err u3007))
(define-constant ERR-FUNDING-REJECTED (err u3008))
(define-constant ERR-INVALID-AMOUNT (err u3009))
(define-constant ERR-INVALID-MILESTONE (err u3010))
(define-constant ERR-PROJECT-EXPIRED (err u3011))
(define-constant ERR-ALREADY-FUNDED (err u3012))
(define-constant ERR-INSUFFICIENT-REPUTATION (err u3013))

;; Project Status Constants
(define-constant STATUS-PROPOSED u1)
(define-constant STATUS-UNDER-REVIEW u2)
(define-constant STATUS-VOTING u3)
(define-constant STATUS-APPROVED u4)
(define-constant STATUS-ACTIVE u5)
(define-constant STATUS-COMPLETED u6)
(define-constant STATUS-CANCELLED u7)
(define-constant STATUS-REJECTED u8)

;; Milestone Status Constants
(define-constant MILESTONE-PENDING u1)
(define-constant MILESTONE-IN-PROGRESS u2)
(define-constant MILESTONE-SUBMITTED u3)
(define-constant MILESTONE-APPROVED u4)
(define-constant MILESTONE-REJECTED u5)
(define-constant MILESTONE-PAID u6)

;; Project Category Constants
(define-constant CATEGORY-INFRASTRUCTURE u1)
(define-constant CATEGORY-DEFI u2)
(define-constant CATEGORY-TOOLING u3)
(define-constant CATEGORY-SECURITY u4)
(define-constant CATEGORY-RESEARCH u5)
(define-constant CATEGORY-EDUCATION u6)

;; Platform constants
(define-constant MIN-PROJECT-BUDGET u50000000) ;; 50 STX minimum
(define-constant MAX-PROJECT-BUDGET u5000000000) ;; 5000 STX maximum
(define-constant MAX-PROJECT-DURATION u52560) ;; ~1 year in blocks
(define-constant MIN-MILESTONE-COUNT u2)
(define-constant MAX-MILESTONE-COUNT u10)
(define-constant PLATFORM-FEE-BPS u300) ;; 3% platform fee
(define-constant BASIS-POINTS u10000)
(define-constant MIN-DEVELOPER-REPUTATION u100)

;; Data Variables
(define-data-var next-project-id uint u1)
(define-data-var total-projects-created uint u0)
(define-data-var total-funding-allocated uint u0)
(define-data-var total-milestones-completed uint u0)
(define-data-var platform-treasury uint u0)
(define-data-var active-projects-count uint u0)

;; Data Maps

;; Project data structure
(define-map projects uint {
    developer: principal,
    title: (string-ascii 128),
    description: (string-ascii 1024),
    category: uint,
    total-budget: uint,
    allocated-budget: uint,
    remaining-budget: uint,
    status: uint,
    created-at: uint,
    start-date: (optional uint),
    deadline: uint,
    milestone-count: uint,
    completed-milestones: uint,
    repository-url: (string-ascii 256),
    is-verified: bool,
    community-score: uint,
    funding-round: uint
})

;; Milestone data structure
(define-map milestones {project-id: uint, milestone-id: uint} {
    title: (string-ascii 128),
    description: (string-ascii 512),
    budget-allocation: uint,
    status: uint,
    due-date: uint,
    submitted-at: (optional uint),
    approved-at: (optional uint),
    deliverable-url: (optional (string-ascii 256)),
    review-feedback: (optional (string-ascii 512))
})

;; Project funding votes (simplified - would integrate with governance contract)
(define-map project-votes uint {
    yes-votes: uint,
    no-votes: uint,
    total-voting-power: uint,
    voting-deadline: uint,
    is-concluded: bool,
    is-approved: bool
})

;; Developer reputation and history
(define-map developer-profiles principal {
    total-projects: uint,
    completed-projects: uint,
    total-funding-received: uint,
    reputation-score: uint,
    success-rate: uint,
    last-project-completion: uint,
    is-verified: bool
})

;; Project funding history
(define-map funding-history uint {
    total-requested: uint,
    total-approved: uint,
    total-disbursed: uint,
    platform-fees: uint,
    funding-source: (string-ascii 64),
    funding-date: uint
})

;; Project reviews and ratings
(define-map project-reviews {project-id: uint, reviewer: principal} {
    rating: uint,
    review: (string-ascii 512),
    created-at: uint,
    is-verified-reviewer: bool
})

;; Helper Functions

;; Calculate platform fee
(define-private (calculate-platform-fee (amount uint))
    (/ (* amount PLATFORM-FEE-BPS) BASIS-POINTS)
)

;; Calculate developer net amount after fees
(define-private (calculate-net-amount (amount uint))
    (- amount (calculate-platform-fee amount))
)

;; Validate project parameters
(define-private (validate-project-params (budget uint) (duration uint) (milestone-count uint))
    (and 
        (>= budget MIN-PROJECT-BUDGET)
        (<= budget MAX-PROJECT-BUDGET)
        (> duration u0)
        (<= duration MAX-PROJECT-DURATION)
        (>= milestone-count MIN-MILESTONE-COUNT)
        (<= milestone-count MAX-MILESTONE-COUNT)
    )
)

;; Check if developer meets reputation requirements
(define-private (check-developer-reputation (developer principal))
    (let (
        (profile (default-to {total-projects: u0, completed-projects: u0, total-funding-received: u0,
                             reputation-score: u0, success-rate: u0, last-project-completion: u0,
                             is-verified: false}
                            (map-get? developer-profiles developer)))
    )
        (or 
            (>= (get reputation-score profile) MIN-DEVELOPER-REPUTATION)
            (get is-verified profile)
            (is-eq (get total-projects profile) u0) ;; Allow new developers
        )
    )
)

;; Update developer profile after project events
(define-private (update-developer-profile (developer principal) (project-id uint) (event-type (string-ascii 32)))
    (let (
        (current-profile (default-to {total-projects: u0, completed-projects: u0, total-funding-received: u0,
                                     reputation-score: u0, success-rate: u0, last-project-completion: u0,
                                     is-verified: false}
                                    (map-get? developer-profiles developer)))
        (project (unwrap! (map-get? projects project-id) false))
    )
        (if (is-eq event-type "project-created")
            (map-set developer-profiles developer 
                (merge current-profile {
                    total-projects: (+ (get total-projects current-profile) u1)
                })
            )
            (if (is-eq event-type "project-completed")
                (let (
                    (new-completed (+ (get completed-projects current-profile) u1))
                    (new-funding (+ (get total-funding-received current-profile) (get total-budget project)))
                    (new-success-rate (/ (* new-completed u100) (get total-projects current-profile)))
                    (reputation-bonus (/ (get total-budget project) u1000000)) ;; 1 point per STX
                )
                    (map-set developer-profiles developer 
                        (merge current-profile {
                            completed-projects: new-completed,
                            total-funding-received: new-funding,
                            success-rate: new-success-rate,
                            reputation-score: (+ (get reputation-score current-profile) reputation-bonus),
                            last-project-completion: stacks-block-height
                        })
                    )
                )
                true
            )
        )
    )
)

;; Public Functions

;; Submit a new project proposal
(define-public (submit-project-proposal
    (title (string-ascii 128))
    (description (string-ascii 1024))
    (category uint)
    (total-budget uint)
    (duration uint)
    (milestone-count uint)
    (repository-url (string-ascii 256))
)
    (let (
        (project-id (var-get next-project-id))
        (deadline (+ stacks-block-height duration))
    )
        ;; Validate inputs
        (asserts! (validate-project-params total-budget duration milestone-count) ERR-INVALID-AMOUNT)
        (asserts! (<= category CATEGORY-EDUCATION) ERR-INVALID-STATUS)
        (asserts! (> (len title) u0) ERR-INVALID-AMOUNT)
        (asserts! (> (len description) u0) ERR-INVALID-AMOUNT)
        (asserts! (check-developer-reputation tx-sender) ERR-INSUFFICIENT-REPUTATION)
        
        ;; Create project record
        (map-set projects project-id {
            developer: tx-sender,
            title: title,
            description: description,
            category: category,
            total-budget: total-budget,
            allocated-budget: u0,
            remaining-budget: u0,
            status: STATUS-PROPOSED,
            created-at: stacks-block-height,
            start-date: none,
            deadline: deadline,
            milestone-count: milestone-count,
            completed-milestones: u0,
            repository-url: repository-url,
            is-verified: false,
            community-score: u0,
            funding-round: u1
        })
        
        ;; Initialize project voting
        (map-set project-votes project-id {
            yes-votes: u0,
            no-votes: u0,
            total-voting-power: u0,
            voting-deadline: (+ stacks-block-height u1440), ;; 24 hours voting period
            is-concluded: false,
            is-approved: false
        })
        
        ;; Update developer profile
        (update-developer-profile tx-sender project-id "project-created")
        
        ;; Update global stats
        (var-set next-project-id (+ project-id u1))
        (var-set total-projects-created (+ (var-get total-projects-created) u1))
        
        (ok project-id)
    )
)

;; Create milestones for an approved project
(define-public (create-milestone
    (project-id uint)
    (milestone-id uint)
    (title (string-ascii 128))
    (description (string-ascii 512))
    (budget-allocation uint)
    (duration uint)
)
    (let (
        (project (unwrap! (map-get? projects project-id) ERR-PROJECT-NOT-FOUND))
        (due-date (+ stacks-block-height duration))
    )
        ;; Validate permissions and status
        (asserts! (is-eq tx-sender (get developer project)) ERR-UNAUTHORIZED)
        (asserts! (is-eq (get status project) STATUS-APPROVED) ERR-INVALID-STATUS)
        (asserts! (<= milestone-id (get milestone-count project)) ERR-INVALID-MILESTONE)
        (asserts! (> budget-allocation u0) ERR-INVALID-AMOUNT)
        
        ;; Create milestone
        (map-set milestones {project-id: project-id, milestone-id: milestone-id} {
            title: title,
            description: description,
            budget-allocation: budget-allocation,
            status: MILESTONE-PENDING,
            due-date: due-date,
            submitted-at: none,
            approved-at: none,
            deliverable-url: none,
            review-feedback: none
        })
        
        (ok true)
    )
)

;; Approve project funding (would be called by governance contract)
(define-public (approve-project-funding (project-id uint))
    (let ((project (unwrap! (map-get? projects project-id) ERR-PROJECT-NOT-FOUND)))
        ;; For now, allow contract owner to approve (would be DAO governance)
        (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-UNAUTHORIZED)
        (asserts! (is-eq (get status project) STATUS-PROPOSED) ERR-INVALID-STATUS)
        
        ;; Update project status
        (map-set projects project-id 
            (merge project {
                status: STATUS-APPROVED,
                allocated-budget: (get total-budget project),
                remaining-budget: (get total-budget project)
            })
        )
        
        ;; Update funding history
        (map-set funding-history project-id {
            total-requested: (get total-budget project),
            total-approved: (get total-budget project),
            total-disbursed: u0,
            platform-fees: (calculate-platform-fee (get total-budget project)),
            funding-source: "dao-treasury",
            funding-date: stacks-block-height
        })
        
        ;; Update global stats
        (var-set total-funding-allocated (+ (var-get total-funding-allocated) (get total-budget project)))
        (var-set active-projects-count (+ (var-get active-projects-count) u1))
        
        (ok true)
    )
)

;; Submit milestone deliverable
(define-public (submit-milestone
    (project-id uint)
    (milestone-id uint)
    (deliverable-url (string-ascii 256))
)
    (let (
        (project (unwrap! (map-get? projects project-id) ERR-PROJECT-NOT-FOUND))
        (milestone (unwrap! (map-get? milestones {project-id: project-id, milestone-id: milestone-id}) 
                           ERR-MILESTONE-NOT-FOUND))
    )
        ;; Validate permissions and status
        (asserts! (is-eq tx-sender (get developer project)) ERR-UNAUTHORIZED)
        (asserts! (is-eq (get status milestone) MILESTONE-PENDING) ERR-INVALID-STATUS)
        (asserts! (> (len deliverable-url) u0) ERR-INVALID-AMOUNT)
        
        ;; Update milestone status
        (map-set milestones {project-id: project-id, milestone-id: milestone-id}
            (merge milestone {
                status: MILESTONE-SUBMITTED,
                submitted-at: (some stacks-block-height),
                deliverable-url: (some deliverable-url)
            })
        )
        
        (ok true)
    )
)

;; Approve milestone and release payment
(define-public (approve-milestone-payment
    (project-id uint)
    (milestone-id uint)
    (feedback (optional (string-ascii 512)))
)
    (let (
        (project (unwrap! (map-get? projects project-id) ERR-PROJECT-NOT-FOUND))
        (milestone (unwrap! (map-get? milestones {project-id: project-id, milestone-id: milestone-id}) 
                           ERR-MILESTONE-NOT-FOUND))
        (payment-amount (calculate-net-amount (get budget-allocation milestone)))
        (platform-fee (calculate-platform-fee (get budget-allocation milestone)))
    )
        ;; For now, allow contract owner to approve (would be community review)
        (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-UNAUTHORIZED)
        (asserts! (is-eq (get status milestone) MILESTONE-SUBMITTED) ERR-INVALID-STATUS)
        (asserts! (>= (get remaining-budget project) (get budget-allocation milestone)) ERR-INSUFFICIENT-FUNDS)
        
        ;; Transfer payment to developer
        (try! (stx-transfer? payment-amount (as-contract tx-sender) (get developer project)))
        
        ;; Update platform treasury
        (var-set platform-treasury (+ (var-get platform-treasury) platform-fee))
        
        ;; Update milestone status
        (map-set milestones {project-id: project-id, milestone-id: milestone-id}
            (merge milestone {
                status: MILESTONE-APPROVED,
                approved-at: (some stacks-block-height),
                review-feedback: feedback
            })
        )
        
        ;; Update project
        (let (
            (new-completed (+ (get completed-milestones project) u1))
            (new-remaining (- (get remaining-budget project) (get budget-allocation milestone)))
            (is-project-complete (is-eq new-completed (get milestone-count project)))
        )
            (map-set projects project-id 
                (merge project {
                    completed-milestones: new-completed,
                    remaining-budget: new-remaining,
                    status: (if is-project-complete STATUS-COMPLETED (get status project))
                })
            )
            
            ;; If project is complete, update developer profile
            (if is-project-complete
                (begin
                    (update-developer-profile (get developer project) project-id "project-completed")
                    (var-set active-projects-count (- (var-get active-projects-count) u1))
                )
                true
            )
        )
        
        ;; Update global stats
        (var-set total-milestones-completed (+ (var-get total-milestones-completed) u1))
        
        (ok payment-amount)
    )
)

;; Reject milestone submission
(define-public (reject-milestone
    (project-id uint)
    (milestone-id uint)
    (feedback (string-ascii 512))
)
    (let (
        (milestone (unwrap! (map-get? milestones {project-id: project-id, milestone-id: milestone-id}) 
                           ERR-MILESTONE-NOT-FOUND))
    )
        ;; For now, allow contract owner to reject (would be community review)
        (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-UNAUTHORIZED)
        (asserts! (is-eq (get status milestone) MILESTONE-SUBMITTED) ERR-INVALID-STATUS)
        
        ;; Update milestone status
        (map-set milestones {project-id: project-id, milestone-id: milestone-id}
            (merge milestone {
                status: MILESTONE-REJECTED,
                review-feedback: (some feedback)
            })
        )
        
        (ok true)
    )
)

;; Submit project review/rating
(define-public (submit-project-review
    (project-id uint)
    (rating uint)
    (review (string-ascii 512))
)
    (let ((project (unwrap! (map-get? projects project-id) ERR-PROJECT-NOT-FOUND)))
        ;; Validate inputs
        (asserts! (is-eq (get status project) STATUS-COMPLETED) ERR-INVALID-STATUS)
        (asserts! (and (>= rating u1) (<= rating u5)) ERR-INVALID-AMOUNT)
        (asserts! (not (is-eq tx-sender (get developer project))) ERR-UNAUTHORIZED)
        
        ;; Create review
        (map-set project-reviews {project-id: project-id, reviewer: tx-sender} {
            rating: rating,
            review: review,
            created-at: stacks-block-height,
            is-verified-reviewer: false ;; Would check if reviewer is DAO member
        })
        
        (ok true)
    )
)

;; Admin function to verify developer
(define-public (verify-developer (developer principal))
    (let (
        (profile (default-to {total-projects: u0, completed-projects: u0, total-funding-received: u0,
                             reputation-score: u0, success-rate: u0, last-project-completion: u0,
                             is-verified: false}
                            (map-get? developer-profiles developer)))
    )
        (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-UNAUTHORIZED)
        
        (map-set developer-profiles developer 
            (merge profile {is-verified: true})
        )
        
        (ok true)
    )
)

;; Withdraw platform fees (admin only)
(define-public (withdraw-platform-fees (recipient principal))
    (let ((fees (var-get platform-treasury)))
        (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-UNAUTHORIZED)
        (asserts! (> fees u0) ERR-INSUFFICIENT-FUNDS)
        
        (try! (as-contract (stx-transfer? fees tx-sender recipient)))
        (var-set platform-treasury u0)
        
        (ok fees)
    )
)

;; Read-only functions

;; Get project details
(define-read-only (get-project (project-id uint))
    (map-get? projects project-id)
)

;; Get milestone details
(define-read-only (get-milestone (project-id uint) (milestone-id uint))
    (map-get? milestones {project-id: project-id, milestone-id: milestone-id})
)

;; Get developer profile
(define-read-only (get-developer-profile (developer principal))
    (map-get? developer-profiles developer)
)

;; Get project funding history
(define-read-only (get-funding-history (project-id uint))
    (map-get? funding-history project-id)
)

;; Get project review
(define-read-only (get-project-review (project-id uint) (reviewer principal))
    (map-get? project-reviews {project-id: project-id, reviewer: reviewer})
)

;; Get platform statistics
(define-read-only (get-platform-stats)
    {
        total-projects: (var-get total-projects-created),
        total-funding: (var-get total-funding-allocated),
        active-projects: (var-get active-projects-count),
        completed-milestones: (var-get total-milestones-completed),
        platform-treasury: (var-get platform-treasury)
    }
)

;; Get project progress
(define-read-only (get-project-progress (project-id uint))
    (match (map-get? projects project-id)
        project (some {
            completed-milestones: (get completed-milestones project),
            total-milestones: (get milestone-count project),
            progress-percentage: (if (> (get milestone-count project) u0)
                                   (/ (* (get completed-milestones project) u100) 
                                      (get milestone-count project))
                                   u0),
            remaining-budget: (get remaining-budget project)
        })
        none
    )
)

;; title: project-funding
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

