;; title: water-vendor-payment
;; version:
;; summary:
;; description:
;; Water Vendor Payment System
;; A transparent payment and delivery confirmation system for local water sellers

;; Constants
(define-constant CONTRACT-OWNER tx-sender)
(define-constant ERR-NOT-AUTHORIZED (err u100))
(define-constant ERR-VENDOR-NOT-FOUND (err u101))
(define-constant ERR-ORDER-NOT-FOUND (err u102))
(define-constant ERR-INVALID-STATUS (err u103))
(define-constant ERR-INSUFFICIENT-PAYMENT (err u104))
(define-constant ERR-ALREADY-EXISTS (err u105))
(define-constant ERR-INVALID-QUANTITY (err u106))
(define-constant ERR-ORDER-EXPIRED (err u107))
(define-constant ERR-INVALID-RATING (err u108))
(define-constant ERR-VENDOR-INACTIVE (err u109))
(define-constant ERR-PAYMENT-FAILED (err u110))
(define-constant ERR-ALREADY-CONFIRMED (err u111))
(define-constant ERR-INVALID-AMOUNT (err u112))

;; Order status constants
(define-constant STATUS-PENDING u1)
(define-constant STATUS-ACCEPTED u2)
(define-constant STATUS-IN-TRANSIT u3)
(define-constant STATUS-DELIVERED u4)
(define-constant STATUS-CONFIRMED u5)
(define-constant STATUS-CANCELLED u6)
(define-constant STATUS-DISPUTED u7)

;; Configuration constants
(define-constant MIN-ORDER-QUANTITY u1)
(define-constant MAX-ORDER-QUANTITY u100)
(define-constant ORDER-EXPIRY-BLOCKS u144) ;; ~24 hours
(define-constant MIN-RATING u1)
(define-constant MAX-RATING u5)
(define-constant DISPUTE-RESOLUTION-BLOCKS u288) ;; ~48 hours

;; Data Variables
(define-data-var order-nonce uint u0)
(define-data-var vendor-nonce uint u0)
(define-data-var contract-paused bool false)
(define-data-var platform-fee-percentage uint u2) ;; 2% platform fee

;; Data Maps

;; Vendor registry
(define-map vendors
  principal
  {
    name: (string-ascii 50),
    service-area: (string-ascii 100),
    price-per-unit: uint,
    active: bool,
    total-deliveries: uint,
    total-rating-points: uint,
    rating-count: uint,
    joined-at: uint,
    reputation-score: uint
  }
)

;; Order details
(define-map orders
  uint
  {
    customer: principal,
    vendor: principal,
    quantity: uint,
    total-amount: uint,
    delivery-location: (string-ascii 200),
    status: uint,
    created-at: uint,
    accepted-at: uint,
    delivered-at: uint,
    confirmed-at: uint,
    vendor-confirmed: bool,
    customer-confirmed: bool,
    customer-rating: uint,
    notes: (string-ascii 500)
  }
)

;; Payment escrow
(define-map escrow-balances
  uint ;; order-id
  {
    amount: uint,
    locked: bool,
    released: bool,
    refunded: bool
  }
)

;; Customer order history
(define-map customer-orders
  { customer: principal, index: uint }
  uint ;; order-id
)

;; Customer order count
(define-map customer-order-count
  principal
  uint
)

;; Vendor order history
(define-map vendor-orders
  { vendor: principal, index: uint }
  uint ;; order-id
)

;; Vendor order count
(define-map vendor-order-count
  principal
  uint
)

;; Dispute records
(define-map disputes
  uint ;; order-id
  {
    raised-by: principal,
    reason: (string-ascii 500),
    raised-at: uint,
    resolved: bool,
    resolution: (string-ascii 500),
    resolved-at: uint
  }
)

;; Read-only functions

(define-read-only (get-vendor (vendor-address principal))
  (map-get? vendors vendor-address)
)

(define-read-only (get-order (order-id uint))
  (map-get? orders order-id)
)

(define-read-only (get-escrow-balance (order-id uint))
  (map-get? escrow-balances order-id)
)

(define-read-only (get-dispute (order-id uint))
  (map-get? disputes order-id)
)

(define-read-only (get-customer-order-count (customer principal))
  (default-to u0 (map-get? customer-order-count customer))
)

(define-read-only (get-vendor-order-count (vendor principal))
  (default-to u0 (map-get? vendor-order-count vendor))
)

(define-read-only (get-customer-order-by-index (customer principal) (index uint))
  (map-get? customer-orders { customer: customer, index: index })
)

(define-read-only (get-vendor-order-by-index (vendor principal) (index uint))
  (map-get? vendor-orders { vendor: vendor, index: index })
)

(define-read-only (get-vendor-rating (vendor-address principal))
  (match (map-get? vendors vendor-address)
    vendor-data
      (if (> (get rating-count vendor-data) u0)
        (ok (/ (get total-rating-points vendor-data) (get rating-count vendor-data)))
        (ok u0)
      )
    ERR-VENDOR-NOT-FOUND
  )
)

(define-read-only (is-vendor-active (vendor-address principal))
  (match (map-get? vendors vendor-address)
    vendor-data (ok (get active vendor-data))
    ERR-VENDOR-NOT-FOUND
  )
)

(define-read-only (calculate-order-total (vendor-address principal) (quantity uint))
  (match (map-get? vendors vendor-address)
    vendor-data
      (ok (* (get price-per-unit vendor-data) quantity))
    ERR-VENDOR-NOT-FOUND
  )
)

(define-read-only (get-platform-fee (amount uint))
  (/ (* amount (var-get platform-fee-percentage)) u100)
)

(define-read-only (is-contract-paused)
  (ok (var-get contract-paused))
)

(define-read-only (get-order-nonce)
  (ok (var-get order-nonce))
)

;; Private functions

(define-private (is-contract-owner)
  (is-eq tx-sender CONTRACT-OWNER)
)

(define-private (is-order-expired (created-at uint))
  (> stacks-block-height (+ created-at ORDER-EXPIRY-BLOCKS))
)

(define-private (increment-order-nonce)
  (let ((current-nonce (var-get order-nonce)))
    (var-set order-nonce (+ current-nonce u1))
    current-nonce
  )
)

(define-private (increment-vendor-nonce)
  (let ((current-nonce (var-get vendor-nonce)))
    (var-set vendor-nonce (+ current-nonce u1))
    current-nonce
  )
)

(define-private (add-customer-order (customer principal) (order-id uint))
  (let
    (
      (current-count (get-customer-order-count customer))
    )
    (map-set customer-orders { customer: customer, index: current-count } order-id)
    (map-set customer-order-count customer (+ current-count u1))
    (ok true)
  )
)

(define-private (add-vendor-order (vendor principal) (order-id uint))
  (let
    (
      (current-count (get-vendor-order-count vendor))
    )
    (map-set vendor-orders { vendor: vendor, index: current-count } order-id)
    (map-set vendor-order-count vendor (+ current-count u1))
    (ok true)
  )
)

;; Public functions

;; Vendor registration
(define-public (register-vendor (name (string-ascii 50)) (service-area (string-ascii 100)) (price-per-unit uint))
  (begin
    (asserts! (not (var-get contract-paused)) ERR-NOT-AUTHORIZED)
    (asserts! (> price-per-unit u0) ERR-INVALID-AMOUNT)
    (asserts! (is-none (map-get? vendors tx-sender)) ERR-ALREADY-EXISTS)
    
    (ok (map-set vendors tx-sender {
      name: name,
      service-area: service-area,
      price-per-unit: price-per-unit,
      active: true,
      total-deliveries: u0,
      total-rating-points: u0,
      rating-count: u0,
      joined-at: stacks-block-height,
      reputation-score: u100
    }))
  )
)

;; Update vendor profile
(define-public (update-vendor-price (new-price uint))
  (let
    (
      (vendor-data (unwrap! (map-get? vendors tx-sender) ERR-VENDOR-NOT-FOUND))
    )
    (asserts! (> new-price u0) ERR-INVALID-AMOUNT)
    
    (ok (map-set vendors tx-sender
      (merge vendor-data { price-per-unit: new-price })
    ))
  )
)

;; Toggle vendor active status
(define-public (toggle-vendor-status)
  (let
    (
      (vendor-data (unwrap! (map-get? vendors tx-sender) ERR-VENDOR-NOT-FOUND))
    )
    (ok (map-set vendors tx-sender
      (merge vendor-data { active: (not (get active vendor-data)) })
    ))
  )
)

;; Create order
(define-public (create-order 
    (vendor-address principal) 
    (quantity uint) 
    (delivery-location (string-ascii 200))
    (notes (string-ascii 500))
  )
  (let
    (
      (order-id (increment-order-nonce))
      (vendor-data (unwrap! (map-get? vendors vendor-address) ERR-VENDOR-NOT-FOUND))
      (total-amount (* (get price-per-unit vendor-data) quantity))
    )
    (asserts! (not (var-get contract-paused)) ERR-NOT-AUTHORIZED)
    (asserts! (get active vendor-data) ERR-VENDOR-INACTIVE)
    (asserts! (>= quantity MIN-ORDER-QUANTITY) ERR-INVALID-QUANTITY)
    (asserts! (<= quantity MAX-ORDER-QUANTITY) ERR-INVALID-QUANTITY)
    
    ;; Transfer payment to escrow
    (try! (stx-transfer? total-amount tx-sender (as-contract tx-sender)))
    
    ;; Create order record
    (map-set orders order-id {
      customer: tx-sender,
      vendor: vendor-address,
      quantity: quantity,
      total-amount: total-amount,
      delivery-location: delivery-location,
      status: STATUS-PENDING,
      created-at: stacks-block-height,
      accepted-at: u0,
      delivered-at: u0,
      confirmed-at: u0,
      vendor-confirmed: false,
      customer-confirmed: false,
      customer-rating: u0,
      notes: notes
    })
    
    ;; Set escrow
    (map-set escrow-balances order-id {
      amount: total-amount,
      locked: true,
      released: false,
      refunded: false
    })
    
    ;; Add to order histories
    (unwrap! (add-customer-order tx-sender order-id) ERR-PAYMENT-FAILED)
    (unwrap! (add-vendor-order vendor-address order-id) ERR-PAYMENT-FAILED)
    
    (ok order-id)
  )
)

;; Vendor accepts order
(define-public (accept-order (order-id uint))
  (let
    (
      (order-data (unwrap! (map-get? orders order-id) ERR-ORDER-NOT-FOUND))
    )
    (asserts! (is-eq tx-sender (get vendor order-data)) ERR-NOT-AUTHORIZED)
    (asserts! (is-eq (get status order-data) STATUS-PENDING) ERR-INVALID-STATUS)
    (asserts! (not (is-order-expired (get created-at order-data))) ERR-ORDER-EXPIRED)
    
    (ok (map-set orders order-id
      (merge order-data {
        status: STATUS-ACCEPTED,
        accepted-at: stacks-block-height
      })
    ))
  )
)

;; Mark order in transit
(define-public (mark-in-transit (order-id uint))
  (let
    (
      (order-data (unwrap! (map-get? orders order-id) ERR-ORDER-NOT-FOUND))
    )
    (asserts! (is-eq tx-sender (get vendor order-data)) ERR-NOT-AUTHORIZED)
    (asserts! (is-eq (get status order-data) STATUS-ACCEPTED) ERR-INVALID-STATUS)
    
    (ok (map-set orders order-id
      (merge order-data { status: STATUS-IN-TRANSIT })
    ))
  )
)

;; Vendor confirms delivery
(define-public (vendor-confirm-delivery (order-id uint))
  (let
    (
      (order-data (unwrap! (map-get? orders order-id) ERR-ORDER-NOT-FOUND))
    )
    (asserts! (is-eq tx-sender (get vendor order-data)) ERR-NOT-AUTHORIZED)
    (asserts! (is-eq (get status order-data) STATUS-IN-TRANSIT) ERR-INVALID-STATUS)
    (asserts! (not (get vendor-confirmed order-data)) ERR-ALREADY-CONFIRMED)
    
    (ok (map-set orders order-id
      (merge order-data {
        vendor-confirmed: true,
        delivered-at: stacks-block-height,
        status: STATUS-DELIVERED
      })
    ))
  )
)

;; Customer confirms delivery and rates vendor
(define-public (customer-confirm-delivery (order-id uint) (rating uint))
  (let
    (
      (order-data (unwrap! (map-get? orders order-id) ERR-ORDER-NOT-FOUND))
      (vendor-data (unwrap! (map-get? vendors (get vendor order-data)) ERR-VENDOR-NOT-FOUND))
      (escrow-data (unwrap! (map-get? escrow-balances order-id) ERR-ORDER-NOT-FOUND))
      (platform-fee (get-platform-fee (get total-amount order-data)))
      (vendor-payment (- (get total-amount order-data) platform-fee))
    )
    (asserts! (is-eq tx-sender (get customer order-data)) ERR-NOT-AUTHORIZED)
    (asserts! (is-eq (get status order-data) STATUS-DELIVERED) ERR-INVALID-STATUS)
    (asserts! (get vendor-confirmed order-data) ERR-INVALID-STATUS)
    (asserts! (not (get customer-confirmed order-data)) ERR-ALREADY-CONFIRMED)
    (asserts! (>= rating MIN-RATING) ERR-INVALID-RATING)
    (asserts! (<= rating MAX-RATING) ERR-INVALID-RATING)
    (asserts! (get locked escrow-data) ERR-PAYMENT-FAILED)
    (asserts! (not (get released escrow-data)) ERR-PAYMENT-FAILED)
    
    ;; Release payment to vendor
    (try! (as-contract (stx-transfer? vendor-payment tx-sender (get vendor order-data))))
    
    ;; Transfer platform fee to contract owner
    (try! (as-contract (stx-transfer? platform-fee tx-sender CONTRACT-OWNER)))
    
    ;; Update escrow status
    (map-set escrow-balances order-id
      (merge escrow-data {
        locked: false,
        released: true
      })
    )
    
    ;; Update order
    (map-set orders order-id
      (merge order-data {
        customer-confirmed: true,
        status: STATUS-CONFIRMED,
        confirmed-at: stacks-block-height,
        customer-rating: rating
      })
    )
    
    ;; Update vendor stats
    (map-set vendors (get vendor order-data)
      (merge vendor-data {
        total-deliveries: (+ (get total-deliveries vendor-data) u1),
        total-rating-points: (+ (get total-rating-points vendor-data) rating),
        rating-count: (+ (get rating-count vendor-data) u1)
      })
    )
    
    (ok true)
  )
)

;; Cancel order (only before acceptance)
(define-public (cancel-order (order-id uint))
  (let
    (
      (order-data (unwrap! (map-get? orders order-id) ERR-ORDER-NOT-FOUND))
      (escrow-data (unwrap! (map-get? escrow-balances order-id) ERR-ORDER-NOT-FOUND))
    )
    (asserts! (is-eq tx-sender (get customer order-data)) ERR-NOT-AUTHORIZED)
    (asserts! (is-eq (get status order-data) STATUS-PENDING) ERR-INVALID-STATUS)
    (asserts! (get locked escrow-data) ERR-PAYMENT-FAILED)
    (asserts! (not (get refunded escrow-data)) ERR-PAYMENT-FAILED)
    
    ;; Refund customer
    (try! (as-contract (stx-transfer? (get amount escrow-data) tx-sender (get customer order-data))))
    
    ;; Update escrow
    (map-set escrow-balances order-id
      (merge escrow-data {
        locked: false,
        refunded: true
      })
    )
    
    ;; Update order status
    (ok (map-set orders order-id
      (merge order-data { status: STATUS-CANCELLED })
    ))
  )
)

;; Raise dispute
(define-public (raise-dispute (order-id uint) (reason (string-ascii 500)))
  (let
    (
      (order-data (unwrap! (map-get? orders order-id) ERR-ORDER-NOT-FOUND))
    )
    (asserts! 
      (or 
        (is-eq tx-sender (get customer order-data))
        (is-eq tx-sender (get vendor order-data))
      )
      ERR-NOT-AUTHORIZED
    )
    (asserts! (is-none (map-get? disputes order-id)) ERR-ALREADY-EXISTS)
    
    (map-set disputes order-id {
      raised-by: tx-sender,
      reason: reason,
      raised-at: stacks-block-height,
      resolved: false,
      resolution: "",
      resolved-at: u0
    })
    
    (ok (map-set orders order-id
      (merge order-data { status: STATUS-DISPUTED })
    ))
  )
)

;; Resolve dispute (admin only)
(define-public (resolve-dispute 
    (order-id uint) 
    (refund-customer bool) 
    (resolution (string-ascii 500))
  )
  (let
    (
      (order-data (unwrap! (map-get? orders order-id) ERR-ORDER-NOT-FOUND))
      (dispute-data (unwrap! (map-get? disputes order-id) ERR-ORDER-NOT-FOUND))
      (escrow-data (unwrap! (map-get? escrow-balances order-id) ERR-ORDER-NOT-FOUND))
    )
    (asserts! (is-contract-owner) ERR-NOT-AUTHORIZED)
    (asserts! (is-eq (get status order-data) STATUS-DISPUTED) ERR-INVALID-STATUS)
    (asserts! (not (get resolved dispute-data)) ERR-ALREADY-EXISTS)
    
    (if refund-customer
      ;; Refund customer
      (begin
        (try! (as-contract (stx-transfer? (get amount escrow-data) tx-sender (get customer order-data))))
        (map-set escrow-balances order-id
          (merge escrow-data {
            locked: false,
            refunded: true
          })
        )
      )
      ;; Pay vendor
      (begin
        (try! (as-contract (stx-transfer? (get amount escrow-data) tx-sender (get vendor order-data))))
        (map-set escrow-balances order-id
          (merge escrow-data {
            locked: false,
            released: true
          })
        )
      )
    )
    
    ;; Update dispute
    (map-set disputes order-id
      (merge dispute-data {
        resolved: true,
        resolution: resolution,
        resolved-at: stacks-block-height
      })
    )
    
    (ok true)
  )
)

;; Admin function to pause contract
(define-public (toggle-contract-pause)
  (begin
    (asserts! (is-contract-owner) ERR-NOT-AUTHORIZED)
    (ok (var-set contract-paused (not (var-get contract-paused))))
  )
)

;; Admin function to update platform fee
(define-public (update-platform-fee (new-fee-percentage uint))
  (begin
    (asserts! (is-contract-owner) ERR-NOT-AUTHORIZED)
    (asserts! (<= new-fee-percentage u10) ERR-INVALID-AMOUNT) ;; Max 10%
    (ok (var-set platform-fee-percentage new-fee-percentage))
  )
)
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

