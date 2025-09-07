;; Blockchain Agnostic Smart Contract Framework
;; Written in Clarity for Stacks blockchain using Clarinet


;; Contract constants
(define-constant CONTRACT_OWNER tx-sender)
(define-constant ERR_UNAUTHORIZED (err u1001))
(define-constant ERR_INVALID_CHAIN (err u1002))
(define-constant ERR_INVALID_OPERATION (err u1003))
(define-constant ERR_INSUFFICIENT_BALANCE (err u1004))
(define-constant ERR_OPERATION_NOT_FOUND (err u1005))
(define-constant ERR_ALREADY_EXECUTED (err u1006))
(define-constant ERR_CONTRACT_PAUSED (err u1007))

;; Data structures
(define-map supported-chains 
  { chain-identifier: uint } 
  { 
    chain-name: (string-ascii 50),
    is-active: bool,
    bridge-address: (optional (buff 32)),
    gas-limit: uint
  }
)

(define-map cross-chain-operations
  { operation-id: uint }
  {
    from-chain: uint,
    to-chain: uint,
    sender: principal,
    recipient: (buff 32),
    amount: uint,
    token-contract: (optional principal),
    status: (string-ascii 20),
    executed: bool,
    tx-hash: (optional (buff 32))
  }
)

(define-map user-balances
  { user: principal, chain-identifier: uint }
  { balance: uint }
)

(define-map authorized-validators
  { validator: principal }
  { is-active: bool }
)

;; Data variables
(define-data-var next-operation-id uint u1)
(define-data-var contract-paused bool false)
(define-data-var total-operations uint u0)

;; Private functions
(define-private (is-contract-owner (user principal))
  (is-eq user CONTRACT_OWNER)
)

(define-private (is-authorized-validator (validator principal))
  (default-to false 
    (get is-active (map-get? authorized-validators { validator: validator }))
  )
)

(define-private (is-chain-supported (chain-identifier uint))
  (match (map-get? supported-chains { chain-identifier: chain-identifier })
    chain-data (get is-active chain-data)
    false
  )
)

(define-private (is-valid-amount (amount uint))
  (> amount u0)
)

;; Administrative functions
(define-public (add-supported-chain 
  (chain-identifier uint) 
  (chain-name (string-ascii 50)) 
  (bridge-address (optional (buff 32)))
  (gas-limit uint)
)
  (begin
    (asserts! (is-contract-owner tx-sender) ERR_UNAUTHORIZED)
    (asserts! (not (var-get contract-paused)) ERR_CONTRACT_PAUSED)
    (ok (map-set supported-chains 
      { chain-identifier: chain-identifier }
      {
        chain-name: chain-name,
        is-active: true,
        bridge-address: bridge-address,
        gas-limit: gas-limit
      }
    ))
  )
)

(define-public (update-chain-status (chain-identifier uint) (is-active bool))
  (begin
    (asserts! (is-contract-owner tx-sender) ERR_UNAUTHORIZED)
    (match (map-get? supported-chains { chain-identifier: chain-identifier })
      chain-data 
        (ok (map-set supported-chains 
          { chain-identifier: chain-identifier }
          (merge chain-data { is-active: is-active })
        ))
      ERR_INVALID_CHAIN
    )
  )
)

(define-public (remove-chain (chain-identifier uint))
  (begin
    (asserts! (is-contract-owner tx-sender) ERR_UNAUTHORIZED)
    (asserts! (is-chain-supported chain-identifier) ERR_INVALID_CHAIN)
    (ok (map-delete supported-chains { chain-identifier: chain-identifier }))
  )
)

;; Validator management
(define-public (add-validator (validator principal))
  (begin
    (asserts! (is-contract-owner tx-sender) ERR_UNAUTHORIZED)
    (asserts! (not (var-get contract-paused)) ERR_CONTRACT_PAUSED)
    (ok (map-set authorized-validators
      { validator: validator }
      { is-active: true }
    ))
  )
)

(define-public (remove-validator (validator principal))
  (begin
    (asserts! (is-contract-owner tx-sender) ERR_UNAUTHORIZED)
    (ok (map-delete authorized-validators { validator: validator }))
  )
)

(define-public (toggle-validator-status (validator principal))
  (begin
    (asserts! (is-contract-owner tx-sender) ERR_UNAUTHORIZED)
    (match (map-get? authorized-validators { validator: validator })
      validator-data
        (ok (map-set authorized-validators
          { validator: validator }
          { is-active: (not (get is-active validator-data)) }
        ))
      ERR_UNAUTHORIZED
    )
  )
)

;; Cross-chain operation functions
(define-public (initiate-cross-chain-transfer
  (to-chain uint)
  (recipient (buff 32))
  (amount uint)
  (token-contract (optional principal))
)
  (let 
    (
      (operation-id (var-get next-operation-id))
      (current-chain u1)
    )
    (begin
      (asserts! (not (var-get contract-paused)) ERR_CONTRACT_PAUSED)
      (asserts! (is-chain-supported to-chain) ERR_INVALID_CHAIN)
      (asserts! (is-valid-amount amount) ERR_INVALID_OPERATION)
      (asserts! (not (is-eq current-chain to-chain)) ERR_INVALID_OPERATION)
      
      ;; Create cross-chain operation record
      (map-set cross-chain-operations
        { operation-id: operation-id }
        {
          from-chain: current-chain,
          to-chain: to-chain,
          sender: tx-sender,
          recipient: recipient,
          amount: amount,
          token-contract: token-contract,
          status: "pending",
          executed: false,
          tx-hash: none
        }
      )
      
      ;; Update counters
      (var-set next-operation-id (+ operation-id u1))
      (var-set total-operations (+ (var-get total-operations) u1))
      
      (ok operation-id)
    )
  )
)

(define-public (validate-cross-chain-operation 
  (operation-id uint) 
  (tx-hash (buff 32))
)
  (begin
    (asserts! (is-authorized-validator tx-sender) ERR_UNAUTHORIZED)
    (asserts! (not (var-get contract-paused)) ERR_CONTRACT_PAUSED)
    (match (map-get? cross-chain-operations { operation-id: operation-id })
      operation-data
        (begin
          (asserts! (not (get executed operation-data)) ERR_ALREADY_EXECUTED)
          (asserts! (is-eq (get status operation-data) "pending") ERR_INVALID_OPERATION)
          (map-set cross-chain-operations
            { operation-id: operation-id }
            (merge operation-data {
              status: "validated",
              executed: true,
              tx-hash: (some tx-hash)
            })
          )
          (ok true)
        )
      ERR_OPERATION_NOT_FOUND
    )
  )
)

(define-public (reject-cross-chain-operation (operation-id uint))
  (begin
    (asserts! (is-authorized-validator tx-sender) ERR_UNAUTHORIZED)
    (asserts! (not (var-get contract-paused)) ERR_CONTRACT_PAUSED)
    (match (map-get? cross-chain-operations { operation-id: operation-id })
      operation-data
        (begin
          (asserts! (not (get executed operation-data)) ERR_ALREADY_EXECUTED)
          (asserts! (is-eq (get status operation-data) "pending") ERR_INVALID_OPERATION)
          (map-set cross-chain-operations
            { operation-id: operation-id }
            (merge operation-data {
              status: "rejected",
              executed: true
            })
          )
          (ok true)
        )
      ERR_OPERATION_NOT_FOUND
    )
  )
)

;; Balance management functions
(define-public (deposit-to-chain (chain-identifier uint) (amount uint))
  (let 
    (
      (current-balance 
        (default-to u0 
          (get balance (map-get? user-balances { user: tx-sender, chain-identifier: chain-identifier }))
        )
      )
    )
    (begin
      (asserts! (not (var-get contract-paused)) ERR_CONTRACT_PAUSED)
      (asserts! (is-chain-supported chain-identifier) ERR_INVALID_CHAIN)
      (asserts! (is-valid-amount amount) ERR_INVALID_OPERATION)
      
      (map-set user-balances
        { user: tx-sender, chain-identifier: chain-identifier }
        { balance: (+ current-balance amount) }
      )
      
      (ok (+ current-balance amount))
    )
  )
)

(define-public (withdraw-from-chain (chain-identifier uint) (amount uint))
  (let 
    (
      (current-balance 
        (default-to u0 
          (get balance (map-get? user-balances { user: tx-sender, chain-identifier: chain-identifier }))
        )
      )
    )
    (begin
      (asserts! (not (var-get contract-paused)) ERR_CONTRACT_PAUSED)
      (asserts! (is-chain-supported chain-identifier) ERR_INVALID_CHAIN)
      (asserts! (>= current-balance amount) ERR_INSUFFICIENT_BALANCE)
      
      (map-set user-balances
        { user: tx-sender, chain-identifier: chain-identifier }
        { balance: (- current-balance amount) }
      )
      
      (ok (- current-balance amount))
    )
  )
)

(define-public (transfer-balance 
  (from-chain uint) 
  (to-chain uint) 
  (amount uint)
)
  (let 
    (
      (from-balance 
        (default-to u0 
          (get balance (map-get? user-balances { user: tx-sender, chain-identifier: from-chain }))
        )
      )
      (to-balance 
        (default-to u0 
          (get balance (map-get? user-balances { user: tx-sender, chain-identifier: to-chain }))
        )
      )
    )
    (begin
      (asserts! (not (var-get contract-paused)) ERR_CONTRACT_PAUSED)
      (asserts! (is-chain-supported from-chain) ERR_INVALID_CHAIN)
      (asserts! (is-chain-supported to-chain) ERR_INVALID_CHAIN)
      (asserts! (>= from-balance amount) ERR_INSUFFICIENT_BALANCE)
      (asserts! (not (is-eq from-chain to-chain)) ERR_INVALID_OPERATION)
      
      ;; Update balances
      (map-set user-balances
        { user: tx-sender, chain-identifier: from-chain }
        { balance: (- from-balance amount) }
      )
      
      (map-set user-balances
        { user: tx-sender, chain-identifier: to-chain }
        { balance: (+ to-balance amount) }
      )
      
      (ok true)
    )
  )
)

;; Emergency functions
(define-public (pause-contract)
  (begin
    (asserts! (is-contract-owner tx-sender) ERR_UNAUTHORIZED)
    (var-set contract-paused true)
    (ok true)
  )
)

(define-public (unpause-contract)
  (begin
    (asserts! (is-contract-owner tx-sender) ERR_UNAUTHORIZED)
    (var-set contract-paused false)
    (ok true)
  )
)

;; Read-only functions
(define-read-only (get-chain-info (chain-identifier uint))
  (map-get? supported-chains { chain-identifier: chain-identifier })
)

(define-read-only (get-operation-details (operation-id uint))
  (map-get? cross-chain-operations { operation-id: operation-id })
)

(define-read-only (get-user-balance (user principal) (chain-identifier uint))
  (default-to u0 
    (get balance (map-get? user-balances { user: user, chain-identifier: chain-identifier }))
  )
)

(define-read-only (is-validator (validator principal))
  (is-authorized-validator validator)
)

(define-read-only (get-next-operation-id)
  (var-get next-operation-id)
)

(define-read-only (is-contract-paused)
  (var-get contract-paused)
)

(define-read-only (get-total-operations)
  (var-get total-operations)
)

(define-read-only (get-contract-owner)
  CONTRACT_OWNER
)

(define-read-only (get-operation-status (operation-id uint))
  (match (map-get? cross-chain-operations { operation-id: operation-id })
    operation-data (some (get status operation-data))
    none
  )
)

;; Utility functions
(define-read-only (get-user-total-balance (user principal))
  (+ 
    (+ (get-user-balance user u1) (get-user-balance user u2))
    (get-user-balance user u3)
  )
)

(define-read-only (is-operation-pending (operation-id uint))
  (match (get-operation-status operation-id)
    status (is-eq status "pending")
    false
  )
)

(define-read-only (is-operation-completed (operation-id uint))
  (match (map-get? cross-chain-operations { operation-id: operation-id })
    operation-data (get executed operation-data)
    false
  )
)