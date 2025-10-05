;; Governance Framework Contract
;; Comprehensive governance system for organizational decision-making
;; Built by Trust Machines for enterprise governance

;; Error constants
(define-constant ERR-UNAUTHORIZED (err u501))
(define-constant ERR-PROPOSAL-NOT-FOUND (err u502))
(define-constant ERR-PROPOSAL-EXPIRED (err u503))
(define-constant ERR-PROPOSAL-NOT-ACTIVE (err u504))
(define-constant ERR-ALREADY-VOTED (err u505))
(define-constant ERR-INSUFFICIENT-VOTING-POWER (err u506))
(define-constant ERR-PROPOSAL-NOT-PASSED (err u507))
(define-constant ERR-PROPOSAL-ALREADY-EXECUTED (err u508))
(define-constant ERR-EXECUTION-FAILED (err u509))
(define-constant ERR-INVALID-QUORUM (err u510))
(define-constant ERR-INVALID-THRESHOLD (err u511))
(define-constant ERR-PROPOSAL-TOO-EARLY (err u512))
(define-constant ERR-INVALID-DELEGATION (err u513))
(define-constant ERR-VETO_PERIOD_ACTIVE (err u514))
(define-constant ERR-EMERGENCY-ONLY (err u515))

;; Proposal status constants
(define-constant STATUS-PENDING u0)
(define-constant STATUS-ACTIVE u1)
(define-constant STATUS-PASSED u2)
(define-constant STATUS-FAILED u3)
(define-constant STATUS-EXECUTED u4)
(define-constant STATUS-CANCELLED u5)
(define-constant STATUS-VETOED u6)

;; Proposal type constants
(define-constant TYPE-STANDARD u0)
(define-constant TYPE-EMERGENCY u1)
(define-constant TYPE-CONSTITUTIONAL u2)
(define-constant TYPE-TREASURY u3)

;; Role constants
(define-constant ROLE-ADMIN u1)
(define-constant ROLE-PROPOSER u2)
(define-constant ROLE-EXECUTOR u4)
(define-constant ROLE-VETO-POWER u8)
(define-constant ROLE-EMERGENCY-ADMIN u16)

;; Governance configuration
(define-data-var contract-owner principal tx-sender)
(define-data-var proposal-counter uint u0)
(define-data-var voting-period uint u1008) ;; ~1 week in blocks
(define-data-var execution-delay uint u144)  ;; ~1 day in blocks
(define-data-var emergency-voting-period uint u144) ;; ~1 day for emergency proposals
(define-data-var quorum-threshold uint u2000) ;; 20% in basis points
(define-data-var pass-threshold uint u5000)   ;; 50% in basis points
(define-data-var veto-period uint u288)      ;; ~2 days in blocks
(define-data-var proposal-deposit uint u100000) ;; Required deposit to create proposal

;; Advanced governance settings
(define-data-var delegation-enabled bool true)
(define-data-var quadratic-voting bool false)
(define-data-var reputation-weighted bool false)
(define-data-var multi-stage-voting bool false)

;; User management
(define-map user-roles principal uint)
(define-map user-voting-power principal uint)
(define-map user-reputation principal uint)
(define-map delegations { delegator: principal } { delegate: principal, amount: uint })

;; Proposal data structure
(define-map proposals
  uint
  {
    proposer: principal,
    title: (string-ascii 100),
    description: (string-ascii 500),
    proposal-type: uint,
    status: uint,
    start-block: uint,
    end-block: uint,
    execution-block: uint,
    yes-votes: uint,
    no-votes: uint,
    abstain-votes: uint,
    total-voting-power: uint,
    quorum-required: uint,
    pass-threshold-required: uint,
    executed: bool,
    vetoed: bool,
    deposit-amount: uint
  }
)

;; Voting records
(define-map votes
  { proposal-id: uint, voter: principal }
  {
    vote: uint,        ;; 0 = no, 1 = yes, 2 = abstain
    voting-power: uint,
    block-height: uint
  }
)

;; Execution queue for passed proposals
(define-map execution-queue
  uint
  {
    proposal-id: uint,
    execution-block: uint,
    executed: bool
  }
)

;; Governance statistics
(define-map governance-stats
  principal
  {
    proposals-created: uint,
    votes-cast: uint,
    voting-power-used: uint,
    reputation-score: uint
  }
)

;; Helper functions

(define-private (has-role (user principal) (role uint))
  (> (bit-and (default-to u0 (map-get? user-roles user)) role) u0)
)

(define-private (is-admin (user principal))
  (or (is-eq user (var-get contract-owner)) (has-role user ROLE-ADMIN))
)

(define-private (can-propose (user principal))
  (or (is-admin user) (has-role user ROLE-PROPOSER) (> (get-voting-power user) u0))
)

(define-private (get-effective-voting-power (user principal))
  (let
    (
      (base-power (default-to u0 (map-get? user-voting-power user)))
      (reputation (if (var-get reputation-weighted) (default-to u100 (map-get? user-reputation user)) u100))
    )
    (if (var-get quadratic-voting)
      ;; Square root for quadratic voting (simplified)
      (/ (* base-power reputation) u100)
      (* base-power (/ reputation u100))
    )
  )
)

(define-private (calculate-quorum-met (proposal-id uint))
  (match (map-get? proposals proposal-id)
    proposal
    (let
      (
        (total-votes (+ (+ (get yes-votes proposal) (get no-votes proposal)) (get abstain-votes proposal)))
        (required-quorum (/ (* (get total-voting-power proposal) (get quorum-required proposal)) u10000))
      )
      (>= total-votes required-quorum)
    )
    false
  )
)

(define-private (calculate-proposal-passed (proposal-id uint))
  (match (map-get? proposals proposal-id)
    proposal
    (let
      (
        (yes-votes (get yes-votes proposal))
        (total-votes (+ (get yes-votes proposal) (get no-votes proposal)))
        (required-yes (/ (* total-votes (get pass-threshold-required proposal)) u10000))
      )
      (and
        (calculate-quorum-met proposal-id)
        (>= yes-votes required-yes)
      )
    )
    false
  )
)

(define-private (is-proposal-active (proposal-id uint))
  (match (map-get? proposals proposal-id)
    proposal
    (and
      (is-eq (get status proposal) STATUS-ACTIVE)
      (>= stacks-block-height (get start-block proposal))
      (< stacks-block-height (get end-block proposal))
    )
    false
  )
)

(define-private (update-user-stats (user principal) (vote-power uint))
  (let
    (
      (current-stats (default-to { proposals-created: u0, votes-cast: u0, voting-power-used: u0, reputation-score: u100 }
                                  (map-get? governance-stats user)))
    )
    (map-set governance-stats
      user
      (merge current-stats {
        votes-cast: (+ (get votes-cast current-stats) u1),
        voting-power-used: (+ (get voting-power-used current-stats) vote-power)
      })
    )
  )
)

;; Read-only functions

(define-read-only (get-voting-power (user principal))
  (default-to u0 (map-get? user-voting-power user))
)

(define-read-only (get-proposal (proposal-id uint))
  (ok (map-get? proposals proposal-id))
)

(define-read-only (get-vote (proposal-id uint) (voter principal))
  (ok (map-get? votes { proposal-id: proposal-id, voter: voter }))
)

(define-read-only (get-governance-config)
  (ok {
    voting-period: (var-get voting-period),
    execution-delay: (var-get execution-delay),
    emergency-voting-period: (var-get emergency-voting-period),
    quorum-threshold: (var-get quorum-threshold),
    pass-threshold: (var-get pass-threshold),
    veto-period: (var-get veto-period),
    proposal-deposit: (var-get proposal-deposit),
    delegation-enabled: (var-get delegation-enabled),
    quadratic-voting: (var-get quadratic-voting),
    reputation-weighted: (var-get reputation-weighted),
    multi-stage-voting: (var-get multi-stage-voting)
  })
)

(define-read-only (get-user-stats (user principal))
  (ok (map-get? governance-stats user))
)

(define-read-only (get-user-roles (user principal))
  (ok (default-to u0 (map-get? user-roles user)))
)

(define-read-only (get-delegation (delegator principal))
  (ok (map-get? delegations { delegator: delegator }))
)

;; Public functions

;; Create a new governance proposal
(define-public (create-proposal
  (title (string-ascii 100))
  (description (string-ascii 500))
  (proposal-type uint)
  (custom-voting-period (optional uint))
  (custom-quorum (optional uint))
)
  (let
    (
      (proposal-id (+ (var-get proposal-counter) u1))
      (current-block stacks-block-height)
      (voting-period-blocks (if (is-eq proposal-type TYPE-EMERGENCY)
                              (var-get emergency-voting-period)
                              (default-to (var-get voting-period) custom-voting-period)))
      (quorum-req (default-to (var-get quorum-threshold) custom-quorum))
      (total-power (get-total-voting-power))
    )
    (begin
      ;; Check authorization
      (asserts! (can-propose tx-sender) ERR-UNAUTHORIZED)
      
      ;; Validate inputs
      (asserts! (and (>= quorum-req u0) (<= quorum-req u10000)) ERR-INVALID-QUORUM)
      (asserts! (and (>= proposal-type u0) (<= proposal-type u3)) ERR-UNAUTHORIZED)
      
      ;; Create proposal
      (map-set proposals
        proposal-id
        {
          proposer: tx-sender,
          title: title,
          description: description,
          proposal-type: proposal-type,
          status: STATUS-ACTIVE,
          start-block: current-block,
          end-block: (+ current-block voting-period-blocks),
          execution-block: (+ current-block voting-period-blocks (var-get execution-delay)),
          yes-votes: u0,
          no-votes: u0,
          abstain-votes: u0,
          total-voting-power: total-power,
          quorum-required: quorum-req,
          pass-threshold-required: (var-get pass-threshold),
          executed: false,
          vetoed: false,
          deposit-amount: (var-get proposal-deposit)
        }
      )
      
      ;; Update counter and user stats
      (var-set proposal-counter proposal-id)
      (update-proposer-stats tx-sender)
      
      ;; Emit event
      (print {
        type: "proposal-created",
        proposal-id: proposal-id,
        proposer: tx-sender,
        title: title,
        proposal-type: proposal-type
      })
      
      (ok proposal-id)
    )
  )
)

;; Cast a vote on a proposal
(define-public (vote (proposal-id uint) (vote-choice uint) (voting-power-override (optional uint)))
  (let
    (
      (voter tx-sender)
      (effective-power (default-to (get-effective-voting-power voter) voting-power-override))
      (existing-vote (map-get? votes { proposal-id: proposal-id, voter: voter }))
    )
    (begin
      ;; Validate proposal and voting conditions
      (asserts! (is-some (map-get? proposals proposal-id)) ERR-PROPOSAL-NOT-FOUND)
      (asserts! (is-proposal-active proposal-id) ERR-PROPOSAL-NOT-ACTIVE)
      (asserts! (is-none existing-vote) ERR-ALREADY-VOTED)
      (asserts! (and (>= vote-choice u0) (<= vote-choice u2)) ERR-UNAUTHORIZED)
      (asserts! (> effective-power u0) ERR-INSUFFICIENT-VOTING-POWER)
      
      ;; Record vote
      (map-set votes
        { proposal-id: proposal-id, voter: voter }
        {
          vote: vote-choice,
          voting-power: effective-power,
          block-height: stacks-block-height
        }
      )
      
      ;; Update proposal vote counts
      (update-proposal-votes proposal-id vote-choice effective-power)
      
      ;; Update user statistics
      (update-user-stats voter effective-power)
      
      ;; Emit event
      (print {
        type: "vote-cast",
        proposal-id: proposal-id,
        voter: voter,
        vote: vote-choice,
        voting-power: effective-power
      })
      
      (ok true)
    )
  )
)

;; Execute a passed proposal
(define-public (execute-proposal (proposal-id uint))
  (let
    (
      (proposal (unwrap! (map-get? proposals proposal-id) ERR-PROPOSAL-NOT-FOUND))
      (current-block stacks-block-height)
    )
    (begin
      ;; Validate execution conditions
      (asserts! (not (get executed proposal)) ERR-PROPOSAL-ALREADY-EXECUTED)
      (asserts! (not (get vetoed proposal)) ERR-VETO_PERIOD_ACTIVE)
      (asserts! (>= current-block (get execution-block proposal)) ERR-PROPOSAL-TOO-EARLY)
      (asserts! (calculate-proposal-passed proposal-id) ERR-PROPOSAL-NOT-PASSED)
      
      ;; Check executor permissions
      (asserts! (or (is-admin tx-sender) (has-role tx-sender ROLE-EXECUTOR)) ERR-UNAUTHORIZED)
      
      ;; Mark as executed
      (map-set proposals
        proposal-id
        (merge proposal { executed: true, status: STATUS-EXECUTED })
      )
      
      ;; Add to execution queue (for tracking)
      (map-set execution-queue
        proposal-id
        {
          proposal-id: proposal-id,
          execution-block: current-block,
          executed: true
        }
      )
      
      ;; Emit event
      (print {
        type: "proposal-executed",
        proposal-id: proposal-id,
        executor: tx-sender,
        block: current-block
      })
      
      (ok true)
    )
  )
)

;; Veto a proposal (for users with veto power)
(define-public (veto-proposal (proposal-id uint) (reason (string-ascii 200)))
  (let
    (
      (proposal (unwrap! (map-get? proposals proposal-id) ERR-PROPOSAL-NOT-FOUND))
      (veto-deadline (+ (get end-block proposal) (var-get veto-period)))
    )
    (begin
      ;; Check veto permissions and timing
      (asserts! (has-role tx-sender ROLE-VETO-POWER) ERR-UNAUTHORIZED)
      (asserts! (<= stacks-block-height veto-deadline) ERR-PROPOSAL-EXPIRED)
      (asserts! (not (get executed proposal)) ERR-PROPOSAL-ALREADY-EXECUTED)
      (asserts! (not (get vetoed proposal)) ERR-PROPOSAL-ALREADY-EXECUTED)
      
      ;; Mark as vetoed
      (map-set proposals
        proposal-id
        (merge proposal { vetoed: true, status: STATUS-VETOED })
      )
      
      ;; Emit event
      (print {
        type: "proposal-vetoed",
        proposal-id: proposal-id,
        veto-user: tx-sender,
        reason: reason
      })
      
      (ok true)
    )
  )
)

;; Administrative functions

(define-public (set-voting-power (user principal) (power uint))
  (begin
    (asserts! (is-admin tx-sender) ERR-UNAUTHORIZED)
    (map-set user-voting-power user power)
    (ok true)
  )
)

(define-public (grant-role (user principal) (role uint))
  (begin
    (asserts! (is-admin tx-sender) ERR-UNAUTHORIZED)
    (let ((current-roles (default-to u0 (map-get? user-roles user))))
      (map-set user-roles user (bit-or current-roles role))
    )
    (ok true)
  )
)

(define-public (revoke-role (user principal) (role uint))
  (begin
    (asserts! (is-admin tx-sender) ERR-UNAUTHORIZED)
    (let ((current-roles (default-to u0 (map-get? user-roles user))))
      (map-set user-roles user (bit-and current-roles (bit-not role)))
    )
    (ok true)
  )
)

(define-public (update-governance-parameters
  (new-voting-period (optional uint))
  (new-execution-delay (optional uint))
  (new-quorum-threshold (optional uint))
  (new-pass-threshold (optional uint))
)
  (begin
    (asserts! (is-admin tx-sender) ERR-UNAUTHORIZED)
    
    (match new-voting-period period (var-set voting-period period) false)
    (match new-execution-delay delay (var-set execution-delay delay) false)
    (match new-quorum-threshold quorum 
      (begin
        (asserts! (and (>= quorum u0) (<= quorum u10000)) ERR-INVALID-QUORUM)
        (var-set quorum-threshold quorum)
      )
      false
    )
    (match new-pass-threshold threshold
      (begin
        (asserts! (and (>= threshold u0) (<= threshold u10000)) ERR-INVALID-THRESHOLD)
        (var-set pass-threshold threshold)
      )
      false
    )
    
    (ok true)
  )
)

;; Delegation functions
(define-public (delegate-voting-power (delegate principal) (amount uint))
  (begin
    (asserts! (var-get delegation-enabled) ERR-INVALID-DELEGATION)
    (asserts! (>= (get-voting-power tx-sender) amount) ERR-INSUFFICIENT-VOTING-POWER)
    
    (map-set delegations
      { delegator: tx-sender }
      { delegate: delegate, amount: amount }
    )
    
    ;; Update voting powers
    (map-set user-voting-power tx-sender (- (get-voting-power tx-sender) amount))
    (map-set user-voting-power delegate (+ (get-voting-power delegate) amount))
    
    (ok true)
  )
)

;; Helper functions for internal use
(define-private (get-total-voting-power)
  ;; This would need to be implemented based on specific tokenomics
  ;; For now, return a placeholder value
  u1000000
)

(define-private (update-proposal-votes (proposal-id uint) (vote-choice uint) (power uint))
  (match (map-get? proposals proposal-id)
    proposal
    (let
      (
        (updated-proposal
          (if (is-eq vote-choice u0)
            (merge proposal { no-votes: (+ (get no-votes proposal) power) })
            (if (is-eq vote-choice u1)
              (merge proposal { yes-votes: (+ (get yes-votes proposal) power) })
              (merge proposal { abstain-votes: (+ (get abstain-votes proposal) power) })
            )
          )
        )
      )
      (map-set proposals proposal-id updated-proposal)
    )
    false
  )
)

(define-private (update-proposer-stats (user principal))
  (let
    (
      (current-stats (default-to { proposals-created: u0, votes-cast: u0, voting-power-used: u0, reputation-score: u100 }
                                  (map-get? governance-stats user)))
    )
    (map-set governance-stats
      user
      (merge current-stats { proposals-created: (+ (get proposals-created current-stats) u1) })
    )
  )
)

;; Emergency functions
(define-public (emergency-cancel-proposal (proposal-id uint))
  (let ((proposal (unwrap! (map-get? proposals proposal-id) ERR-PROPOSAL-NOT-FOUND)))
    (begin
      (asserts! (has-role tx-sender ROLE-EMERGENCY-ADMIN) ERR-UNAUTHORIZED)
      (asserts! (not (get executed proposal)) ERR-PROPOSAL-ALREADY-EXECUTED)
      
      (map-set proposals
        proposal-id
        (merge proposal { status: STATUS-CANCELLED })
      )
      
      (ok true)
    )
  )
)

;; Transfer contract ownership
(define-public (transfer-ownership (new-owner principal))
  (begin
    (asserts! (is-eq tx-sender (var-get contract-owner)) ERR-UNAUTHORIZED)
    (var-set contract-owner new-owner)
    (map-set user-roles new-owner ROLE-ADMIN)
    (ok true)
  )
)


;; title: governance-framework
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

