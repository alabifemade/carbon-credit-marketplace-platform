;; Credit Trading Contract
;; Facilitate trading of verified carbon credits between parties

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u200))
(define-constant err-not-found (err u201))
(define-constant err-unauthorized (err u202))
(define-constant err-invalid-input (err u203))
(define-constant err-insufficient-funds (err u204))
(define-constant err-trade-not-active (err u205))
(define-constant err-invalid-price (err u206))
(define-constant err-self-trade (err u207))

;; Trade status constants
(define-constant status-active "active")
(define-constant status-completed "completed")
(define-constant status-cancelled "cancelled")
(define-constant status-expired "expired")

;; Data Variables
(define-data-var next-listing-id uint u1)
(define-data-var next-trade-id uint u1)
(define-data-var platform-fee-rate uint u250) ;; 2.5% in basis points
(define-data-var min-trade-amount uint u100) ;; Minimum credits per trade
(define-data-var max-listing-duration uint u4320) ;; ~30 days in blocks

;; Data Maps
(define-map credit-listings uint {
    seller: principal,
    credit-id: uint,
    quantity: uint,
    price-per-credit: uint,
    total-value: uint,
    currency: (string-ascii 10),
    listing-type: (string-ascii 20), ;; "fixed-price", "auction", "negotiable"
    status: (string-ascii 20),
    created-at: uint,
    expires-at: uint,
    min-quantity: uint
})

(define-map trade-offers uint {
    buyer: principal,
    listing-id: uint,
    quantity: uint,
    offered-price: uint,
    offer-expires-at: uint,
    status: (string-ascii 20),
    created-at: uint
})

(define-map completed-trades uint {
    trade-id: uint,
    listing-id: uint,
    seller: principal,
    buyer: principal,
    credit-id: uint,
    quantity: uint,
    price-per-credit: uint,
    total-amount: uint,
    platform-fee: uint,
    completed-at: uint,
    settlement-hash: (string-ascii 64)
})

(define-map user-balances principal {
    stx-balance: uint,
    escrowed-stx: uint,
    total-credits-owned: uint,
    total-credits-sold: uint,
    reputation-score: uint
})

(define-map credit-ownership (tuple (credit-id uint) (owner principal)) uint)
(define-map seller-listings principal (list 50 uint))
(define-map buyer-offers principal (list 30 uint))
(define-map credit-trade-history uint (list 100 uint))

;; Market statistics
(define-map market-stats (string-ascii 20) {
    total-volume: uint,
    total-trades: uint,
    average-price: uint,
    last-updated: uint
})

;; Read-only functions
(define-read-only (get-listing (listing-id uint))
    (map-get? credit-listings listing-id)
)

(define-read-only (get-trade-offer (offer-id uint))
    (map-get? trade-offers offer-id)
)

(define-read-only (get-completed-trade (trade-id uint))
    (map-get? completed-trades trade-id)
)

(define-read-only (get-user-balance (user principal))
    (default-to { stx-balance: u0, escrowed-stx: u0, total-credits-owned: u0, total-credits-sold: u0, reputation-score: u50 } 
                (map-get? user-balances user))
)

(define-read-only (get-credit-ownership (credit-id uint) (owner principal))
    (default-to u0 (map-get? credit-ownership (tuple (credit-id credit-id) (owner owner))))
)

(define-read-only (get-seller-listings (seller principal))
    (default-to (list) (map-get? seller-listings seller))
)

(define-read-only (get-buyer-offers (buyer principal))
    (default-to (list) (map-get? buyer-offers buyer))
)

(define-read-only (get-credit-trade-history (credit-id uint))
    (default-to (list) (map-get? credit-trade-history credit-id))
)

(define-read-only (get-market-stats (period (string-ascii 20)))
    (default-to { total-volume: u0, total-trades: u0, average-price: u0, last-updated: u0 }
                (map-get? market-stats period))
)

(define-read-only (get-platform-fee-rate)
    (var-get platform-fee-rate)
)

(define-read-only (calculate-platform-fee (trade-amount uint))
    (/ (* trade-amount (var-get platform-fee-rate)) u10000)
)

(define-read-only (get-active-listings-count)
    (var-get next-listing-id)
)

(define-read-only (is-listing-active (listing-id uint))
    (match (get-listing listing-id)
        listing (and 
            (is-eq (get status listing) status-active)
            (> (get expires-at listing) block-height)
        )
        false
    )
)

;; Public functions
(define-public (create-listing (credit-id uint) (quantity uint) (price-per-credit uint) (currency (string-ascii 10)) (listing-type (string-ascii 20)) (duration uint) (min-quantity uint))
    (let (
        (listing-id (var-get next-listing-id))
        (seller tx-sender)
        (current-listings (get-seller-listings seller))
        (total-value (* quantity price-per-credit))
        (owned-credits (get-credit-ownership credit-id seller))
    )
        (asserts! (>= owned-credits quantity) err-insufficient-funds)
        (asserts! (> quantity u0) err-invalid-input)
        (asserts! (> price-per-credit u0) err-invalid-price)
        (asserts! (<= duration (var-get max-listing-duration)) err-invalid-input)
        (asserts! (<= min-quantity quantity) err-invalid-input)
        
        (map-set credit-listings listing-id {
            seller: seller,
            credit-id: credit-id,
            quantity: quantity,
            price-per-credit: price-per-credit,
            total-value: total-value,
            currency: currency,
            listing-type: listing-type,
            status: status-active,
            created-at: block-height,
            expires-at: (+ block-height duration),
            min-quantity: min-quantity
        })
        
        ;; Lock credits in escrow
        (map-set credit-ownership (tuple (credit-id credit-id) (owner seller)) (- owned-credits quantity))
        
        ;; Update seller's listing history
        (map-set seller-listings seller (unwrap! (as-max-len? (append current-listings listing-id) u50) err-invalid-input))
        
        (var-set next-listing-id (+ listing-id u1))
        (ok listing-id)
    )
)

(define-public (make-offer (listing-id uint) (quantity uint) (offered-price uint) (offer-duration uint))
    (let (
        (listing (unwrap! (get-listing listing-id) err-not-found))
        (buyer tx-sender)
        (offer-id (var-get next-trade-id))
        (current-offers (get-buyer-offers buyer))
        (total-offer-value (* quantity offered-price))
        (buyer-balance (get-user-balance buyer))
    )
        (asserts! (is-listing-active listing-id) err-trade-not-active)
        (asserts! (not (is-eq buyer (get seller listing))) err-self-trade)
        (asserts! (>= quantity (get min-quantity listing)) err-invalid-input)
        (asserts! (<= quantity (get quantity listing)) err-invalid-input)
        (asserts! (>= (get stx-balance buyer-balance) total-offer-value) err-insufficient-funds)
        
        (map-set trade-offers offer-id {
            buyer: buyer,
            listing-id: listing-id,
            quantity: quantity,
            offered-price: offered-price,
            offer-expires-at: (+ block-height offer-duration),
            status: status-active,
            created-at: block-height
        })
        
        ;; Escrow the offer amount
        (map-set user-balances buyer (merge buyer-balance {
            stx-balance: (- (get stx-balance buyer-balance) total-offer-value),
            escrowed-stx: (+ (get escrowed-stx buyer-balance) total-offer-value)
        }))
        
        ;; Update buyer's offer history
        (map-set buyer-offers buyer (unwrap! (as-max-len? (append current-offers offer-id) u30) err-invalid-input))
        
        (var-set next-trade-id (+ offer-id u1))
        (ok offer-id)
    )
)

(define-public (accept-offer (offer-id uint))
    (let (
        (offer (unwrap! (get-trade-offer offer-id) err-not-found))
        (listing (unwrap! (get-listing (get listing-id offer)) err-not-found))
        (seller tx-sender)
        (buyer (get buyer offer))
        (trade-id (var-get next-trade-id))
        (quantity (get quantity offer))
        (price-per-credit (get offered-price offer))
        (total-amount (* quantity price-per-credit))
        (platform-fee (calculate-platform-fee total-amount))
        (seller-amount (- total-amount platform-fee))
    )
        (asserts! (is-eq seller (get seller listing)) err-unauthorized)
        (asserts! (is-eq (get status offer) status-active) err-trade-not-active)
        (asserts! (> (get offer-expires-at offer) block-height) err-trade-not-active)
        
        ;; Complete the trade
        (try! (complete-trade-settlement trade-id listing offer seller-amount platform-fee))
        
        ;; Mark offer as completed
        (map-set trade-offers offer-id (merge offer { status: status-completed }))
        
        ;; Update listing quantity or mark as completed
        (if (is-eq quantity (get quantity listing))
            (map-set credit-listings (get listing-id offer) (merge listing { status: status-completed }))
            (map-set credit-listings (get listing-id offer) (merge listing { quantity: (- (get quantity listing) quantity) }))
        )
        
        (var-set next-trade-id (+ trade-id u1))
        (ok trade-id)
    )
)

(define-public (buy-direct (listing-id uint) (quantity uint))
    (let (
        (listing (unwrap! (get-listing listing-id) err-not-found))
        (buyer tx-sender)
        (seller (get seller listing))
        (trade-id (var-get next-trade-id))
        (price-per-credit (get price-per-credit listing))
        (total-amount (* quantity price-per-credit))
        (platform-fee (calculate-platform-fee total-amount))
        (seller-amount (- total-amount platform-fee))
        (buyer-balance (get-user-balance buyer))
    )
        (asserts! (is-listing-active listing-id) err-trade-not-active)
        (asserts! (not (is-eq buyer seller)) err-self-trade)
        (asserts! (>= quantity (get min-quantity listing)) err-invalid-input)
        (asserts! (<= quantity (get quantity listing)) err-invalid-input)
        (asserts! (>= (get stx-balance buyer-balance) total-amount) err-insufficient-funds)
        (asserts! (is-eq (get listing-type listing) "fixed-price") err-invalid-input)
        
        ;; Transfer payment from buyer to seller
        (try! (stx-transfer? seller-amount buyer seller))
        (try! (stx-transfer? platform-fee buyer contract-owner))
        
        ;; Transfer credits from seller to buyer
        (try! (transfer-credits (get credit-id listing) seller buyer quantity))
        
        ;; Record completed trade
        (map-set completed-trades trade-id {
            trade-id: trade-id,
            listing-id: listing-id,
            seller: seller,
            buyer: buyer,
            credit-id: (get credit-id listing),
            quantity: quantity,
            price-per-credit: price-per-credit,
            total-amount: total-amount,
            platform-fee: platform-fee,
            completed-at: block-height,
            settlement-hash: "direct-purchase"
        })
        
        ;; Update listing quantity or mark as completed
        (if (is-eq quantity (get quantity listing))
            (map-set credit-listings listing-id (merge listing { status: status-completed }))
            (map-set credit-listings listing-id (merge listing { quantity: (- (get quantity listing) quantity) }))
        )
        
        ;; Update user stats
        (unwrap-panic (update-user-trading-stats seller buyer quantity total-amount))
        
        ;; Update market stats
        (unwrap-panic (update-market-stats quantity total-amount price-per-credit))
        
        (var-set next-trade-id (+ trade-id u1))
        (ok trade-id)
    )
)

(define-public (cancel-listing (listing-id uint))
    (let (
        (listing (unwrap! (get-listing listing-id) err-not-found))
        (seller tx-sender)
    )
        (asserts! (is-eq seller (get seller listing)) err-unauthorized)
        (asserts! (is-eq (get status listing) status-active) err-trade-not-active)
        
        ;; Return credits to seller
        (let ((credit-id (get credit-id listing))
              (quantity (get quantity listing))
              (current-ownership (get-credit-ownership credit-id seller)))
            (map-set credit-ownership (tuple (credit-id credit-id) (owner seller)) (+ current-ownership quantity))
        )
        
        ;; Mark listing as cancelled
        (map-set credit-listings listing-id (merge listing { status: status-cancelled }))
        
        (ok true)
    )
)

(define-public (cancel-offer (offer-id uint))
    (let (
        (offer (unwrap! (get-trade-offer offer-id) err-not-found))
        (buyer tx-sender)
        (buyer-balance (get-user-balance buyer))
        (escrowed-amount (* (get quantity offer) (get offered-price offer)))
    )
        (asserts! (is-eq buyer (get buyer offer)) err-unauthorized)
        (asserts! (is-eq (get status offer) status-active) err-trade-not-active)
        
        ;; Return escrowed funds to buyer
        (map-set user-balances buyer (merge buyer-balance {
            stx-balance: (+ (get stx-balance buyer-balance) escrowed-amount),
            escrowed-stx: (- (get escrowed-stx buyer-balance) escrowed-amount)
        }))
        
        ;; Mark offer as cancelled
        (map-set trade-offers offer-id (merge offer { status: status-cancelled }))
        
        (ok true)
    )
)

(define-public (deposit-stx (amount uint))
    (let (
        (user tx-sender)
        (current-balance (get-user-balance user))
    )
        (asserts! (> amount u0) err-invalid-input)
        (try! (stx-transfer? amount user (as-contract tx-sender)))
        
        (map-set user-balances user (merge current-balance {
            stx-balance: (+ (get stx-balance current-balance) amount)
        }))
        
        (ok amount)
    )
)

(define-public (withdraw-stx (amount uint))
    (let (
        (user tx-sender)
        (current-balance (get-user-balance user))
    )
        (asserts! (> amount u0) err-invalid-input)
        (asserts! (>= (get stx-balance current-balance) amount) err-insufficient-funds)
        
        (try! (as-contract (stx-transfer? amount tx-sender user)))
        
        (map-set user-balances user (merge current-balance {
            stx-balance: (- (get stx-balance current-balance) amount)
        }))
        
        (ok amount)
    )
)

;; Admin functions
(define-public (set-platform-fee-rate (new-rate uint))
    (begin
        (asserts! (is-eq tx-sender contract-owner) err-owner-only)
        (asserts! (<= new-rate u1000) err-invalid-input) ;; Max 10%
        (var-set platform-fee-rate new-rate)
        (ok new-rate)
    )
)

(define-public (set-min-trade-amount (new-amount uint))
    (begin
        (asserts! (is-eq tx-sender contract-owner) err-owner-only)
        (var-set min-trade-amount new-amount)
        (ok new-amount)
    )
)

;; Private functions
(define-private (transfer-credits (credit-id uint) (from principal) (to principal) (amount uint))
    (let (
        (from-balance (get-credit-ownership credit-id from))
        (to-balance (get-credit-ownership credit-id to))
    )
        (asserts! (>= from-balance amount) err-insufficient-funds)
        
        (map-set credit-ownership (tuple (credit-id credit-id) (owner from)) (- from-balance amount))
        (map-set credit-ownership (tuple (credit-id credit-id) (owner to)) (+ to-balance amount))
        
        (ok true)
    )
)

(define-private (complete-trade-settlement (trade-id uint) (listing { seller: principal, credit-id: uint, quantity: uint, price-per-credit: uint, total-value: uint, currency: (string-ascii 10), listing-type: (string-ascii 20), status: (string-ascii 20), created-at: uint, expires-at: uint, min-quantity: uint }) (offer { buyer: principal, listing-id: uint, quantity: uint, offered-price: uint, offer-expires-at: uint, status: (string-ascii 20), created-at: uint }) (seller-amount uint) (platform-fee uint))
    (let (
        (seller (get seller listing))
        (buyer (get buyer offer))
        (quantity (get quantity offer))
        (buyer-balance (get-user-balance buyer))
        (total-amount (+ seller-amount platform-fee))
    )
        ;; Transfer escrowed funds
        (map-set user-balances buyer (merge buyer-balance {
            escrowed-stx: (- (get escrowed-stx buyer-balance) total-amount)
        }))
        
        ;; Pay seller and platform fee
        (try! (as-contract (stx-transfer? seller-amount tx-sender seller)))
        (try! (as-contract (stx-transfer? platform-fee tx-sender contract-owner)))
        
        ;; Transfer credits
        (try! (transfer-credits (get credit-id listing) seller buyer quantity))
        
        ;; Record trade
        (map-set completed-trades trade-id {
            trade-id: trade-id,
            listing-id: (get listing-id offer),
            seller: seller,
            buyer: buyer,
            credit-id: (get credit-id listing),
            quantity: quantity,
            price-per-credit: (get offered-price offer),
            total-amount: total-amount,
            platform-fee: platform-fee,
            completed-at: block-height,
            settlement-hash: "offer-accepted"
        })
        
        (ok true)
    )
)

(define-private (update-user-trading-stats (seller principal) (buyer principal) (quantity uint) (total-amount uint))
    (let (
        (seller-balance (get-user-balance seller))
        (buyer-balance (get-user-balance buyer))
    )
        ;; Update seller stats
        (map-set user-balances seller (merge seller-balance {
            total-credits-sold: (+ (get total-credits-sold seller-balance) quantity),
            reputation-score: (if (> (+ (get reputation-score seller-balance) u1) u100) u100 (+ (get reputation-score seller-balance) u1))
        }))
        
        ;; Update buyer stats
        (map-set user-balances buyer (merge buyer-balance {
            total-credits-owned: (+ (get total-credits-owned buyer-balance) quantity),
            reputation-score: (if (> (+ (get reputation-score buyer-balance) u1) u100) u100 (+ (get reputation-score buyer-balance) u1))
        }))
        
        (ok true)
    )
)

(define-private (update-market-stats (quantity uint) (total-amount uint) (price-per-credit uint))
    (let (
        (current-stats (get-market-stats "monthly"))
        (new-total-volume (+ (get total-volume current-stats) total-amount))
        (new-total-trades (+ (get total-trades current-stats) u1))
        (new-average-price (if (> new-total-trades u0) (/ new-total-volume new-total-trades) u0))
    )
        (map-set market-stats "monthly" {
            total-volume: new-total-volume,
            total-trades: new-total-trades,
            average-price: new-average-price,
            last-updated: block-height
        })
        (ok true)
    )
)


;; title: credit-trading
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

