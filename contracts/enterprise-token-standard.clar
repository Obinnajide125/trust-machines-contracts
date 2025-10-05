;; Enterprise Token Standard Contract
;; Production-grade token implementation with enterprise features
;; Built by Trust Machines for institutional use cases

;; Fungible Token Definition
(define-fungible-token enterprise-token)

;; Error constants
(define-constant ERR-UNAUTHORIZED (err u401))
(define-constant ERR-NOT-TOKEN-OWNER (err u402))
(define-constant ERR-INSUFFICIENT-BALANCE (err u403))
(define-constant ERR-INVALID-RECIPIENT (err u404))
(define-constant ERR-CONTRACT-PAUSED (err u405))
(define-constant ERR-TRANSFER-RESTRICTED (err u406))
(define-constant ERR-INVALID-AMOUNT (err u407))
(define-constant ERR-RATE-LIMITED (err u408))
(define-constant ERR-BLACKLISTED (err u409))
(define-constant ERR-NOT-WHITELISTED (err u410))
(define-constant ERR-VESTING-LOCKED (err u411))
(define-constant ERR-COMPLIANCE-FAILED (err u412))

;; Role constants
(define-constant ROLE-ADMIN u1)
(define-constant ROLE-MINTER u2)
(define-constant ROLE-BURNER u4)
(define-constant ROLE-COMPLIANCE-OFFICER u8)
(define-constant ROLE-EMERGENCY-ADMIN u16)

;; Compliance mode constants
(define-constant COMPLIANCE-NONE u0)
(define-constant COMPLIANCE-BASIC u1)
(define-constant COMPLIANCE-FULL u2)

;; Token metadata and configuration
(define-data-var token-name (string-ascii 32) "")
(define-data-var token-symbol (string-ascii 10) "")
(define-data-var token-decimals uint u6)
(define-data-var token-total-supply uint u0)
(define-data-var contract-owner principal tx-sender)
(define-data-var contract-paused bool false)
(define-data-var compliance-mode uint COMPLIANCE-NONE)
(define-data-var transfer-fee uint u0)
(define-data-var max-supply uint u0)

;; Advanced configuration
(define-data-var rate-limit-enabled bool false)
(define-data-var rate-limit-amount uint u1000000) ;; Max transfer per block
(define-data-var whitelist-enabled bool false)
(define-data-var blacklist-enabled bool false)
(define-data-var vesting-enabled bool false)

;; Token allowances for approvals
(define-map token-allowances { owner: principal, spender: principal } uint)

;; Role management
(define-map user-roles principal uint)

;; Compliance and restrictions
(define-map address-whitelist principal bool)
(define-map address-blacklist principal bool)
(define-map transfer-restrictions principal uint) ;; Timestamp until restricted
(define-map rate-limits { user: principal, block: uint } { amount: uint }) ;; Amount transferred in block

;; Vesting data
(define-map vesting-schedules
  principal
  {
    total-amount: uint,
    vested-amount: uint,
    start-block: uint,
    cliff-blocks: uint,
    vesting-blocks: uint
  }
)

;; Audit trail
(define-map transaction-logs
  uint
  {
    from: principal,
    to: principal,
    amount: uint,
    block-height: uint,
    transaction-type: (string-ascii 20)
  }
)
(define-data-var log-counter uint u0)

;; Helper functions
(define-private (is-paused)
  (var-get contract-paused)
)

(define-private (has-role (user principal) (role uint))
  (> (bit-and (default-to u0 (map-get? user-roles user)) role) u0)
)

(define-private (is-admin (user principal))
  (or (is-eq user (var-get contract-owner)) (has-role user ROLE-ADMIN))
)

(define-private (check-transfer-allowed (sender principal) (recipient principal) (amount uint))
  (and
    (not (is-paused))
    (not (and (var-get blacklist-enabled) (default-to false (map-get? address-blacklist sender))))
    (not (and (var-get blacklist-enabled) (default-to false (map-get? address-blacklist recipient))))
    (or (not (var-get whitelist-enabled)) (default-to false (map-get? address-whitelist sender)))
    (or (not (var-get whitelist-enabled)) (default-to false (map-get? address-whitelist recipient)))
    (>= (default-to u0 (map-get? transfer-restrictions sender)) stacks-block-height)
    (check-rate-limit sender amount)
    (check-vesting-allowed sender amount)
  )
)

(define-private (check-rate-limit (user principal) (amount uint))
  (if (var-get rate-limit-enabled)
    (let
      (
        (current-block stacks-block-height)
        (current-usage (default-to u0 (get amount (map-get? rate-limits { user: user, block: current-block }))))
      )
      (<= (+ current-usage amount) (var-get rate-limit-amount))
    )
    true
  )
)

(define-private (update-rate-limit (user principal) (amount uint))
  (if (var-get rate-limit-enabled)
    (let
      (
        (current-block stacks-block-height)
        (current-usage (default-to u0 (get amount (map-get? rate-limits { user: user, block: current-block }))))
      )
      (map-set rate-limits
        { user: user, block: current-block }
        { amount: (+ current-usage amount) }
      )
    )
    true
  )
)

(define-private (check-vesting-allowed (user principal) (amount uint))
  (if (var-get vesting-enabled)
    (match (map-get? vesting-schedules user)
      vesting-info
      (let
        (
          (available-amount (calculate-vested-amount user))
          (current-balance (unwrap-panic (get-balance user)))
        )
        (<= amount (- current-balance (- (get total-amount vesting-info) available-amount)))
      )
      true
    )
    true
  )
)

(define-private (calculate-vested-amount (user principal))
  (match (map-get? vesting-schedules user)
    vesting-info
    (let
      (
        (current-block stacks-block-height)
        (start-block (get start-block vesting-info))
        (cliff-blocks (get cliff-blocks vesting-info))
        (vesting-blocks (get vesting-blocks vesting-info))
        (total-amount (get total-amount vesting-info))
      )
      (if (< current-block (+ start-block cliff-blocks))
        u0 ;; Before cliff
        (if (>= current-block (+ start-block vesting-blocks))
          total-amount ;; Fully vested
          ;; Proportionally vested
          (/ (* total-amount (- current-block start-block cliff-blocks)) (- vesting-blocks cliff-blocks))
        )
      )
    )
    u0
  )
)

(define-private (log-transaction (from principal) (to principal) (amount uint) (tx-type (string-ascii 20)))
  (let ((log-id (+ (var-get log-counter) u1)))
    (map-set transaction-logs
      log-id
      {
        from: from,
        to: to,
        amount: amount,
        block-height: stacks-block-height,
        transaction-type: tx-type
      }
    )
    (var-set log-counter log-id)
  )
)

;; SIP-010 Standard Functions
(define-read-only (get-name)
  (ok (var-get token-name))
)

(define-read-only (get-symbol)
  (ok (var-get token-symbol))
)

(define-read-only (get-decimals)
  (ok (var-get token-decimals))
)

(define-read-only (get-balance (who principal))
  (ok (ft-get-balance enterprise-token who))
)

(define-read-only (get-total-supply)
  (ok (var-get token-total-supply))
)

(define-read-only (get-token-uri)
  (ok none)
)

(define-public (transfer (amount uint) (from principal) (to principal) (memo (optional (buff 34))))
  (begin
    (asserts! (or (is-eq tx-sender from) (is-eq contract-caller from)) ERR-NOT-TOKEN-OWNER)
    (asserts! (check-transfer-allowed from to amount) ERR-TRANSFER-RESTRICTED)
    (asserts! (> amount u0) ERR-INVALID-AMOUNT)
    (asserts! (>= (unwrap-panic (get-balance from)) amount) ERR-INSUFFICIENT-BALANCE)
    
    ;; Update rate limits
    (update-rate-limit from amount)
    
    ;; Perform transfer
    (try! (ft-transfer? enterprise-token amount from to))
    
    ;; Log transaction
    (log-transaction from to amount "transfer")
    
    ;; Emit transfer event
    (print {
      type: "transfer",
      from: from,
      to: to,
      amount: amount,
      memo: memo
    })
    
    (ok true)
  )
)

;; Enterprise Functions

;; Initialize token
(define-public (initialize
  (name (string-ascii 32))
  (symbol (string-ascii 10))
  (decimals uint)
  (initial-supply uint)
  (max-supply-limit uint)
)
  (begin
    (asserts! (is-admin tx-sender) ERR-UNAUTHORIZED)
    (asserts! (is-eq (var-get token-total-supply) u0) ERR-UNAUTHORIZED) ;; Prevent re-initialization
    
    (var-set token-name name)
    (var-set token-symbol symbol)
    (var-set token-decimals decimals)
    (var-set token-total-supply initial-supply)
    (var-set max-supply max-supply-limit)
    
    ;; Mint initial supply to contract owner
    (unwrap-panic (ft-mint? enterprise-token initial-supply (var-get contract-owner)))
    
    ;; Grant admin role to owner
    (map-set user-roles (var-get contract-owner) ROLE-ADMIN)
    
    (log-transaction (var-get contract-owner) (var-get contract-owner) initial-supply "mint")
    
    (ok true)
  )
)

;; Mint tokens (admin or minter only)
(define-public (mint (amount uint) (to principal))
  (begin
    (asserts! (or (is-admin tx-sender) (has-role tx-sender ROLE-MINTER)) ERR-UNAUTHORIZED)
    (asserts! (not (is-paused)) ERR-CONTRACT-PAUSED)
    (asserts! (> amount u0) ERR-INVALID-AMOUNT)
    (asserts! (<= (+ (var-get token-total-supply) amount) (var-get max-supply)) ERR-INVALID-AMOUNT)
    
    (try! (ft-mint? enterprise-token amount to))
    (var-set token-total-supply (+ (var-get token-total-supply) amount))
    
    (log-transaction tx-sender to amount "mint")
    
    (print {
      type: "mint",
      to: to,
      amount: amount
    })
    
    (ok true)
  )
)

;; Burn tokens
(define-public (burn (amount uint) (from principal))
  (begin
    (asserts! (or (is-admin tx-sender) (has-role tx-sender ROLE-BURNER) (is-eq tx-sender from)) ERR-UNAUTHORIZED)
    (asserts! (not (is-paused)) ERR-CONTRACT-PAUSED)
    (asserts! (> amount u0) ERR-INVALID-AMOUNT)
    (asserts! (>= (unwrap-panic (get-balance from)) amount) ERR-INSUFFICIENT-BALANCE)
    
    (try! (ft-burn? enterprise-token amount from))
    (var-set token-total-supply (- (var-get token-total-supply) amount))
    
    (log-transaction from tx-sender amount "burn")
    
    (print {
      type: "burn",
      from: from,
      amount: amount
    })
    
    (ok true)
  )
)

;; Administrative functions
(define-public (set-pause-status (paused bool))
  (begin
    (asserts! (or (is-admin tx-sender) (has-role tx-sender ROLE-EMERGENCY-ADMIN)) ERR-UNAUTHORIZED)
    (var-set contract-paused paused)
    
    (print {
      type: "pause-status-changed",
      paused: paused,
      admin: tx-sender
    })
    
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

;; Compliance functions
(define-public (enable-compliance-mode (mode uint))
  (begin
    (asserts! (or (is-admin tx-sender) (has-role tx-sender ROLE-COMPLIANCE-OFFICER)) ERR-UNAUTHORIZED)
    (var-set compliance-mode mode)
    (ok true)
  )
)

(define-public (add-to-whitelist (user principal))
  (begin
    (asserts! (or (is-admin tx-sender) (has-role tx-sender ROLE-COMPLIANCE-OFFICER)) ERR-UNAUTHORIZED)
    (map-set address-whitelist user true)
    (ok true)
  )
)

(define-public (remove-from-whitelist (user principal))
  (begin
    (asserts! (or (is-admin tx-sender) (has-role tx-sender ROLE-COMPLIANCE-OFFICER)) ERR-UNAUTHORIZED)
    (map-delete address-whitelist user)
    (ok true)
  )
)

(define-public (add-to-blacklist (user principal))
  (begin
    (asserts! (or (is-admin tx-sender) (has-role tx-sender ROLE-COMPLIANCE-OFFICER)) ERR-UNAUTHORIZED)
    (map-set address-blacklist user true)
    (ok true)
  )
)

(define-public (remove-from-blacklist (user principal))
  (begin
    (asserts! (or (is-admin tx-sender) (has-role tx-sender ROLE-COMPLIANCE-OFFICER)) ERR-UNAUTHORIZED)
    (map-delete address-blacklist user)
    (ok true)
  )
)

;; Read-only functions for enterprise features
(define-read-only (get-contract-info)
  (ok {
    owner: (var-get contract-owner),
    paused: (var-get contract-paused),
    compliance-mode: (var-get compliance-mode),
    max-supply: (var-get max-supply),
    rate-limit-enabled: (var-get rate-limit-enabled),
    whitelist-enabled: (var-get whitelist-enabled),
    blacklist-enabled: (var-get blacklist-enabled),
    vesting-enabled: (var-get vesting-enabled)
  })
)

(define-read-only (get-user-roles (user principal))
  (ok (default-to u0 (map-get? user-roles user)))
)

(define-read-only (is-whitelisted (user principal))
  (ok (default-to false (map-get? address-whitelist user)))
)

(define-read-only (is-blacklisted (user principal))
  (ok (default-to false (map-get? address-blacklist user)))
)

(define-read-only (get-vesting-info (user principal))
  (ok (map-get? vesting-schedules user))
)

(define-read-only (get-available-balance (user principal))
  (let
    (
      (total-balance (unwrap-panic (get-balance user)))
      (vested-amount (calculate-vested-amount user))
    )
    (ok (if (var-get vesting-enabled)
      vested-amount
      total-balance
    ))
  )
)

;; Emergency functions
(define-public (emergency-transfer (from principal) (to principal) (amount uint))
  (begin
    (asserts! (has-role tx-sender ROLE-EMERGENCY-ADMIN) ERR-UNAUTHORIZED)
    (asserts! (> amount u0) ERR-INVALID-AMOUNT)
    (asserts! (>= (unwrap-panic (get-balance from)) amount) ERR-INSUFFICIENT-BALANCE)
    
    (try! (ft-transfer? enterprise-token amount from to))
    (log-transaction from to amount "emergency-transfer")
    
    (print {
      type: "emergency-transfer",
      from: from,
      to: to,
      amount: amount,
      admin: tx-sender
    })
    
    (ok true)
  )
)

;; Transfer ownership
(define-public (transfer-ownership (new-owner principal))
  (begin
    (asserts! (is-eq tx-sender (var-get contract-owner)) ERR-UNAUTHORIZED)
    (var-set contract-owner new-owner)
    (map-set user-roles new-owner ROLE-ADMIN)
    (ok true)
  )
)


;; title: enterprise-token-standard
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

