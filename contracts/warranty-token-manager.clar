;; warranty-token-manager
;; Manages warranty tokens for products with transfer and tracking capabilities

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-not-found (err u101))
(define-constant err-not-authorized (err u102))
(define-constant err-expired (err u103))
(define-constant err-already-exists (err u104))
(define-constant err-invalid-params (err u105))

;; Data Variables
(define-data-var warranty-id-nonce uint u0)
(define-data-var total-warranties uint u0)

;; Data Maps
(define-map warranties
  { warranty-id: uint }
  {
    product-id: (string-ascii 64),
    manufacturer: principal,
    owner: principal,
    issue-date: uint,
    expiry-date: uint,
    coverage-level: (string-ascii 32),
    is-active: bool,
    transfer-count: uint
  }
)

(define-map product-warranties
  { product-id: (string-ascii 64) }
  { warranty-id: uint }
)

(define-map owner-warranty-count
  { owner: principal }
  { count: uint }
)

(define-map service-history
  { warranty-id: uint, event-id: uint }
  {
    service-date: uint,
    service-type: (string-ascii 64),
    service-provider: principal,
    notes: (string-ascii 256)
  }
)

(define-map warranty-event-count
  { warranty-id: uint }
  { count: uint }
)

(define-map recall-notices
  { product-id: (string-ascii 64) }
  {
    recall-date: uint,
    severity: (string-ascii 16),
    description: (string-ascii 256),
    is-active: bool
  }
)

;; Read-only functions
(define-read-only (get-warranty (warranty-id uint))
  (map-get? warranties { warranty-id: warranty-id })
)

(define-read-only (get-warranty-by-product (product-id (string-ascii 64)))
  (match (map-get? product-warranties { product-id: product-id })
    warranty-info (map-get? warranties { warranty-id: (get warranty-id warranty-info) })
    none
  )
)

(define-read-only (get-owner-warranty-count (owner principal))
  (default-to { count: u0 } (map-get? owner-warranty-count { owner: owner }))
)

(define-read-only (get-service-history (warranty-id uint) (event-id uint))
  (map-get? service-history { warranty-id: warranty-id, event-id: event-id })
)

(define-read-only (get-warranty-event-count (warranty-id uint))
  (default-to { count: u0 } (map-get? warranty-event-count { warranty-id: warranty-id }))
)

(define-read-only (get-recall-notice (product-id (string-ascii 64)))
  (map-get? recall-notices { product-id: product-id })
)

(define-read-only (is-warranty-valid (warranty-id uint))
  (match (map-get? warranties { warranty-id: warranty-id })
    warranty (and 
      (get is-active warranty)
      (> (get expiry-date warranty) stacks-block-height)
    )
    false
  )
)

(define-read-only (get-total-warranties)
  (var-get total-warranties)
)

;; Public functions
(define-public (issue-warranty 
  (product-id (string-ascii 64))
  (manufacturer principal)
  (initial-owner principal)
  (duration-blocks uint)
  (coverage-level (string-ascii 32))
)
  (let
    (
      (new-warranty-id (+ (var-get warranty-id-nonce) u1))
      (expiry-date (+ stacks-block-height duration-blocks))
    )
    ;; Check if warranty already exists for product
    (asserts! (is-none (map-get? product-warranties { product-id: product-id })) err-already-exists)
    (asserts! (> duration-blocks u0) err-invalid-params)
    
    ;; Create warranty
    (map-set warranties
      { warranty-id: new-warranty-id }
      {
        product-id: product-id,
        manufacturer: manufacturer,
        owner: initial-owner,
        issue-date: stacks-block-height,
        expiry-date: expiry-date,
        coverage-level: coverage-level,
        is-active: true,
        transfer-count: u0
      }
    )
    
    ;; Map product to warranty
    (map-set product-warranties
      { product-id: product-id }
      { warranty-id: new-warranty-id }
    )
    
    ;; Update owner warranty count
    (map-set owner-warranty-count
      { owner: initial-owner }
      { count: (+ (get count (get-owner-warranty-count initial-owner)) u1) }
    )
    
    ;; Initialize event count
    (map-set warranty-event-count
      { warranty-id: new-warranty-id }
      { count: u0 }
    )
    
    ;; Update counters
    (var-set warranty-id-nonce new-warranty-id)
    (var-set total-warranties (+ (var-get total-warranties) u1))
    
    (ok new-warranty-id)
  )
)

(define-public (transfer-warranty (warranty-id uint) (new-owner principal))
  (let
    (
      (warranty (unwrap! (map-get? warranties { warranty-id: warranty-id }) err-not-found))
      (current-owner (get owner warranty))
    )
    ;; Verify sender is current owner
    (asserts! (is-eq tx-sender current-owner) err-not-authorized)
    ;; Verify warranty is active
    (asserts! (get is-active warranty) err-expired)
    
    ;; Update warranty owner and transfer count
    (map-set warranties
      { warranty-id: warranty-id }
      (merge warranty {
        owner: new-owner,
        transfer-count: (+ (get transfer-count warranty) u1)
      })
    )
    
    ;; Update owner warranty counts
    (map-set owner-warranty-count
      { owner: current-owner }
      { count: (- (get count (get-owner-warranty-count current-owner)) u1) }
    )
    (map-set owner-warranty-count
      { owner: new-owner }
      { count: (+ (get count (get-owner-warranty-count new-owner)) u1) }
    )
    
    (ok true)
  )
)

(define-public (extend-warranty (warranty-id uint) (additional-blocks uint))
  (let
    (
      (warranty (unwrap! (map-get? warranties { warranty-id: warranty-id }) err-not-found))
    )
    ;; Verify sender is owner
    (asserts! (is-eq tx-sender (get owner warranty)) err-not-authorized)
    ;; Verify warranty is active
    (asserts! (get is-active warranty) err-expired)
    (asserts! (> additional-blocks u0) err-invalid-params)
    
    ;; Extend expiry date
    (map-set warranties
      { warranty-id: warranty-id }
      (merge warranty {
        expiry-date: (+ (get expiry-date warranty) additional-blocks)
      })
    )
    
    (ok true)
  )
)

(define-public (upgrade-coverage (warranty-id uint) (new-coverage-level (string-ascii 32)))
  (let
    (
      (warranty (unwrap! (map-get? warranties { warranty-id: warranty-id }) err-not-found))
    )
    ;; Verify sender is owner
    (asserts! (is-eq tx-sender (get owner warranty)) err-not-authorized)
    ;; Verify warranty is valid
    (asserts! (is-warranty-valid warranty-id) err-expired)
    
    ;; Update coverage level
    (map-set warranties
      { warranty-id: warranty-id }
      (merge warranty { coverage-level: new-coverage-level })
    )
    
    (ok true)
  )
)

(define-public (add-service-event 
  (warranty-id uint)
  (service-type (string-ascii 64))
  (notes (string-ascii 256))
)
  (let
    (
      (warranty (unwrap! (map-get? warranties { warranty-id: warranty-id }) err-not-found))
      (event-count (get count (get-warranty-event-count warranty-id)))
      (new-event-id (+ event-count u1))
    )
    ;; Verify warranty exists and is active
    (asserts! (get is-active warranty) err-expired)
    
    ;; Add service event
    (map-set service-history
      { warranty-id: warranty-id, event-id: new-event-id }
      {
        service-date: stacks-block-height,
        service-type: service-type,
        service-provider: tx-sender,
        notes: notes
      }
    )
    
    ;; Update event count
    (map-set warranty-event-count
      { warranty-id: warranty-id }
      { count: new-event-id }
    )
    
    (ok new-event-id)
  )
)

(define-public (create-recall-notice 
  (product-id (string-ascii 64))
  (severity (string-ascii 16))
  (description (string-ascii 256))
)
  (begin
    ;; Only contract owner can create recalls
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    
    (map-set recall-notices
      { product-id: product-id }
      {
        recall-date: stacks-block-height,
        severity: severity,
        description: description,
        is-active: true
      }
    )
    
    (ok true)
  )
)

(define-public (deactivate-warranty (warranty-id uint))
  (let
    (
      (warranty (unwrap! (map-get? warranties { warranty-id: warranty-id }) err-not-found))
    )
    ;; Only owner or contract owner can deactivate
    (asserts! (or 
      (is-eq tx-sender (get owner warranty))
      (is-eq tx-sender contract-owner)
    ) err-not-authorized)
    
    (map-set warranties
      { warranty-id: warranty-id }
      (merge warranty { is-active: false })
    )
    
    (ok true)
  )
)

;; title: warranty-token-manager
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

