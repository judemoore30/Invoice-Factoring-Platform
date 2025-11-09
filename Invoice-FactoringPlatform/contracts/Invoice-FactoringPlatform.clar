;; Invoice Factoring Platform Smart Contract
;; Allows businesses to tokenize and sell invoices to investors

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-not-found (err u101))
(define-constant err-unauthorized (err u102))
(define-constant err-already-exists (err u103))
(define-constant err-invalid-amount (err u104))
(define-constant err-insufficient-funds (err u105))
(define-constant err-invoice-funded (err u106))
(define-constant err-invoice-not-funded (err u107))
(define-constant err-invoice-paid (err u108))
(define-constant err-payment-due (err u109))
(define-constant err-invalid-status (err u110))
(define-constant err-not-debtor (err u111))
(define-constant err-invalid-discount (err u112))

;; Invoice statuses
(define-constant status-pending u1)
(define-constant status-funded u2)
(define-constant status-paid u3)
(define-constant status-defaulted u4)

;; Platform fee (in basis points, 250 = 2.5%)
(define-data-var platform-fee-bps uint u250)

;; Data Variables
(define-data-var invoice-nonce uint u0)

;; Data Maps
(define-map invoices
    uint
    {
        seller: principal,
        debtor: principal,
        invoice-amount: uint,
        discount-rate: uint, ;; in basis points (e.g., 500 = 5%)
        factored-amount: uint, ;; amount seller receives
        created-at: uint, ;; using nonce as timestamp proxy
        due-date-offset: uint, ;; days from creation
        status: uint,
        investor: (optional principal),
        paid-amount: uint
    }
)

(define-map user-invoices
    principal
    (list 100 uint)
)

(define-map investor-invoices
    principal
    (list 100 uint)
)

(define-map debtor-invoices
    principal
    (list 100 uint)
)

;; Platform statistics
(define-map platform-stats
    { key: (string-ascii 20) }
    uint
)

;; Read-only functions

(define-read-only (get-invoice (invoice-id uint))
    (map-get? invoices invoice-id)
)

(define-read-only (get-user-invoices (user principal))
    (default-to (list) (map-get? user-invoices user))
)

(define-read-only (get-investor-invoices (investor principal))
    (default-to (list) (map-get? investor-invoices investor))
)

(define-read-only (get-debtor-invoices (debtor principal))
    (default-to (list) (map-get? debtor-invoices debtor))
)

(define-read-only (get-platform-fee)
    (var-get platform-fee-bps)
)

(define-read-only (calculate-factored-amount (invoice-amount uint) (discount-rate uint))
    (let
        (
            (discount (/ (* invoice-amount discount-rate) u10000))
        )
        (- invoice-amount discount)
    )
)

(define-read-only (calculate-investor-return (invoice-amount uint) (factored-amount uint))
    (- invoice-amount factored-amount)
)

(define-read-only (get-stat (key (string-ascii 20)))
    (default-to u0 (map-get? platform-stats { key: key }))
)

;; Private functions

(define-private (add-to-user-invoices (user principal) (invoice-id uint))
    (let
        (
            (current-list (default-to (list) (map-get? user-invoices user)))
        )
        (map-set user-invoices user (unwrap-panic (as-max-len? (append current-list invoice-id) u100)))
    )
)

(define-private (add-to-investor-invoices (investor principal) (invoice-id uint))
    (let
        (
            (current-list (default-to (list) (map-get? investor-invoices investor)))
        )
        (map-set investor-invoices investor (unwrap-panic (as-max-len? (append current-list invoice-id) u100)))
    )
)

(define-private (add-to-debtor-invoices (debtor principal) (invoice-id uint))
    (let
        (
            (current-list (default-to (list) (map-get? debtor-invoices debtor)))
        )
        (map-set debtor-invoices debtor (unwrap-panic (as-max-len? (append current-list invoice-id) u100)))
    )
)

(define-private (increment-stat (key (string-ascii 20)) (amount uint))
    (let
        (
            (current-value (get-stat key))
        )
        (map-set platform-stats { key: key } (+ current-value amount))
    )
)

;; Public functions

;; Create a new invoice for factoring
(define-public (create-invoice 
    (debtor principal)
    (invoice-amount uint)
    (discount-rate uint)
    (due-date-offset uint))
    (let
        (
            (invoice-id (+ (var-get invoice-nonce) u1))
            (factored-amount (calculate-factored-amount invoice-amount discount-rate))
        )
        ;; Validation
        (asserts! (> invoice-amount u0) err-invalid-amount)
        (asserts! (and (> discount-rate u0) (<= discount-rate u5000)) err-invalid-discount) ;; max 50%
        (asserts! (> due-date-offset u0) err-invalid-amount)
        
        ;; Create invoice
        (map-set invoices invoice-id {
            seller: tx-sender,
            debtor: debtor,
            invoice-amount: invoice-amount,
            discount-rate: discount-rate,
            factored-amount: factored-amount,
            created-at: invoice-id,
            due-date-offset: due-date-offset,
            status: status-pending,
            investor: none,
            paid-amount: u0
        })
        
        ;; Update mappings
        (add-to-user-invoices tx-sender invoice-id)
        (add-to-debtor-invoices debtor invoice-id)
        
        ;; Update nonce and stats
        (var-set invoice-nonce invoice-id)
        (increment-stat "total-invoices" u1)
        (increment-stat "total-volume" invoice-amount)
        
        (ok invoice-id)
    )
)

;; Investor funds an invoice
(define-public (fund-invoice (invoice-id uint))
    (let
        (
            (invoice (unwrap! (get-invoice invoice-id) err-not-found))
            (factored-amount (get factored-amount invoice))
            (platform-fee (/ (* factored-amount (var-get platform-fee-bps)) u10000))
            (seller-amount (- factored-amount platform-fee))
        )
        ;; Validation
        (asserts! (is-eq (get status invoice) status-pending) err-invalid-status)
        
        ;; Transfer funds to seller (minus platform fee)
        (try! (stx-transfer? seller-amount tx-sender (get seller invoice)))
        
        ;; Transfer platform fee
        (try! (stx-transfer? platform-fee tx-sender contract-owner))
        
        ;; Update invoice
        (map-set invoices invoice-id (merge invoice {
            status: status-funded,
            investor: (some tx-sender)
        }))
        
        ;; Add to investor's list
        (add-to-investor-invoices tx-sender invoice-id)
        
        ;; Update stats
        (increment-stat "total-funded" u1)
        (increment-stat "total-funded-volume" factored-amount)
        
        (ok true)
    )
)

;; Debtor pays the invoice
(define-public (pay-invoice (invoice-id uint))
    (let
        (
            (invoice (unwrap! (get-invoice invoice-id) err-not-found))
            (invoice-amount (get invoice-amount invoice))
            (investor (unwrap! (get investor invoice) err-invoice-not-funded))
        )
        ;; Validation
        (asserts! (is-eq tx-sender (get debtor invoice)) err-not-debtor)
        (asserts! (is-eq (get status invoice) status-funded) err-invalid-status)
        
        ;; Transfer full invoice amount to investor
        (try! (stx-transfer? invoice-amount tx-sender investor))
        
        ;; Update invoice
        (map-set invoices invoice-id (merge invoice {
            status: status-paid,
            paid-amount: invoice-amount
        }))
        
        ;; Update stats
        (increment-stat "total-paid" u1)
        (increment-stat "total-paid-volume" invoice-amount)
        
        (ok true)
    )
)

;; Seller can cancel pending invoice
(define-public (cancel-invoice (invoice-id uint))
    (let
        (
            (invoice (unwrap! (get-invoice invoice-id) err-not-found))
        )
        ;; Validation
        (asserts! (is-eq tx-sender (get seller invoice)) err-unauthorized)
        (asserts! (is-eq (get status invoice) status-pending) err-invalid-status)
        
        ;; Delete invoice (or mark as cancelled)
        (map-delete invoices invoice-id)
        
        (ok true)
    )
)

;; Mark invoice as defaulted (only contract owner for now)
(define-public (mark-defaulted (invoice-id uint))
    (let
        (
            (invoice (unwrap! (get-invoice invoice-id) err-not-found))
        )
        ;; Only owner can mark as defaulted
        (asserts! (is-eq tx-sender contract-owner) err-owner-only)
        (asserts! (is-eq (get status invoice) status-funded) err-invalid-status)
        
        ;; Update invoice
        (map-set invoices invoice-id (merge invoice {
            status: status-defaulted
        }))
        
        ;; Update stats
        (increment-stat "total-defaulted" u1)
        
        (ok true)
    )
)

;; Admin: Update platform fee
(define-public (set-platform-fee (new-fee-bps uint))
    (begin
        (asserts! (is-eq tx-sender contract-owner) err-owner-only)
        (asserts! (<= new-fee-bps u1000) err-invalid-amount) ;; max 10%
        (var-set platform-fee-bps new-fee-bps)
        (ok true)
    )
)

;; Initialize stats
(map-set platform-stats { key: "total-invoices" } u0)
(map-set platform-stats { key: "total-volume" } u0)
(map-set platform-stats { key: "total-funded" } u0)
(map-set platform-stats { key: "total-funded-volume" } u0)
(map-set platform-stats { key: "total-paid" } u0)
(map-set platform-stats { key: "total-paid-volume" } u0)
(map-set platform-stats { key: "total-defaulted" } u0)