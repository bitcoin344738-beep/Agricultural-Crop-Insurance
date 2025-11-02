;; title: crop-insurance-oracle
;; version: 1.0.0
;; summary: Parametric crop insurance with weather-based automatic payouts
;; description: Monitor weather data, detect adverse conditions, calculate loss amounts, and trigger automatic compensation

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-not-found (err u101))
(define-constant err-unauthorized (err u102))
(define-constant err-invalid-amount (err u103))
(define-constant err-policy-expired (err u104))
(define-constant err-policy-active (err u105))
(define-constant err-already-claimed (err u106))
(define-constant err-no-trigger (err u107))
(define-constant err-insufficient-funds (err u108))
(define-constant err-invalid-period (err u109))
(define-constant err-oracle-only (err u110))

;; Coverage type constants
(define-constant coverage-drought u1)
(define-constant coverage-flood u2)
(define-constant coverage-frost u3)
(define-constant coverage-heat u4)

;; Policy status constants
(define-constant status-active u1)
(define-constant status-expired u2)
(define-constant status-claimed u3)
(define-constant status-cancelled u4)

;; Weather event severity levels
(define-constant severity-moderate u1)
(define-constant severity-severe u2)
(define-constant severity-extreme u3)

;; Data Variables
(define-data-var policy-nonce uint u0)
(define-data-var total-premiums-collected uint u0)
(define-data-var total-payouts-made uint u0)
(define-data-var oracle-address principal tx-sender)

;; Data Maps

;; Insurance policies
(define-map policies
  uint
  {
    farmer: principal,
    coverage-type: uint,
    coverage-amount: uint,
    premium-paid: uint,
    location: (string-ascii 100),
    crop-type: (string-ascii 50),
    start-block: uint,
    end-block: uint,
    trigger-threshold: uint,
    status: uint,
    payout-amount: uint
  }
)

;; Weather data records
(define-map weather-data
  { policy-id: uint, data-id: uint }
  {
    timestamp: uint,
    rainfall: uint,
    temperature: int,
    humidity: uint,
    wind-speed: uint,
    recorded-by: principal
  }
)

;; Weather data count per policy
(define-map weather-data-count
  uint
  { count: uint }
)

;; Adverse weather events detected
(define-map adverse-events
  uint
  {
    policy-id: uint,
    event-type: uint,
    severity: uint,
    detected-at: uint,
    measurement: uint,
    payout-triggered: bool
  }
)

(define-data-var event-nonce uint u0)

;; Policy statistics by farmer
(define-map farmer-stats
  principal
  {
    total-policies: uint,
    active-policies: uint,
    total-premiums: uint,
    total-payouts: uint
  }
)

;; Private Functions

(define-private (get-weather-data-count (policy-id uint))
  (default-to u0 (get count (map-get? weather-data-count policy-id)))
)

(define-private (increment-weather-data-count (policy-id uint))
  (let
    (
      (current-count (get-weather-data-count policy-id))
    )
    (map-set weather-data-count policy-id { count: (+ current-count u1) })
  )
)

(define-private (calculate-payout (coverage-amount uint) (severity uint))
  (if (is-eq severity severity-extreme)
    coverage-amount
    (if (is-eq severity severity-severe)
      (/ (* coverage-amount u75) u100)
      (/ (* coverage-amount u50) u100)
    )
  )
)

(define-private (is-policy-active (policy-id uint))
  (match (map-get? policies policy-id)
    policy (and
      (is-eq (get status policy) status-active)
      (<= stacks-block-height (get end-block policy))
    )
    false
  )
)

;; Public Functions

;; Create new insurance policy
(define-public (create-policy
    (coverage-type uint)
    (coverage-amount uint)
    (premium-amount uint)
    (location (string-ascii 100))
    (crop-type (string-ascii 50))
    (duration-blocks uint)
    (trigger-threshold uint)
  )
  (let
    (
      (policy-id (+ (var-get policy-nonce) u1))
      (end-block (+ stacks-block-height duration-blocks))
      (farmer-statistics (default-to
        { total-policies: u0, active-policies: u0, total-premiums: u0, total-payouts: u0 }
        (map-get? farmer-stats tx-sender)
      ))
    )
    (asserts! (> coverage-amount u0) err-invalid-amount)
    (asserts! (> premium-amount u0) err-invalid-amount)
    (asserts! (> duration-blocks u0) err-invalid-period)
    (asserts! (or (is-eq coverage-type coverage-drought)
                  (or (is-eq coverage-type coverage-flood)
                      (or (is-eq coverage-type coverage-frost)
                          (is-eq coverage-type coverage-heat)))) err-invalid-amount)
    
    ;; Transfer premium to contract
    (try! (stx-transfer? premium-amount tx-sender (as-contract tx-sender)))
    
    ;; Create policy
    (map-set policies policy-id
      {
        farmer: tx-sender,
        coverage-type: coverage-type,
        coverage-amount: coverage-amount,
        premium-paid: premium-amount,
        location: location,
        crop-type: crop-type,
        start-block: stacks-block-height,
        end-block: end-block,
        trigger-threshold: trigger-threshold,
        status: status-active,
        payout-amount: u0
      }
    )
    
    ;; Initialize weather data count
    (map-set weather-data-count policy-id { count: u0 })
    
    ;; Update farmer statistics
    (map-set farmer-stats tx-sender
      (merge farmer-statistics {
        total-policies: (+ (get total-policies farmer-statistics) u1),
        active-policies: (+ (get active-policies farmer-statistics) u1),
        total-premiums: (+ (get total-premiums farmer-statistics) premium-amount)
      })
    )
    
    ;; Update global statistics
    (var-set total-premiums-collected (+ (var-get total-premiums-collected) premium-amount))
    (var-set policy-nonce policy-id)
    
    (ok policy-id)
  )
)

;; Record weather data (oracle only)
(define-public (record-weather-data
    (policy-id uint)
    (rainfall uint)
    (temperature int)
    (humidity uint)
    (wind-speed uint)
  )
  (let
    (
      (policy (unwrap! (map-get? policies policy-id) err-not-found))
      (data-count (get-weather-data-count policy-id))
      (new-data-id (+ data-count u1))
    )
    (asserts! (is-eq tx-sender (var-get oracle-address)) err-oracle-only)
    (asserts! (is-policy-active policy-id) err-policy-expired)
    
    ;; Record weather data
    (map-set weather-data
      { policy-id: policy-id, data-id: new-data-id }
      {
        timestamp: stacks-block-height,
        rainfall: rainfall,
        temperature: temperature,
        humidity: humidity,
        wind-speed: wind-speed,
        recorded-by: tx-sender
      }
    )
    
    (increment-weather-data-count policy-id)
    
    (ok new-data-id)
  )
)

;; Detect and record adverse weather event
(define-public (detect-adverse-event
    (policy-id uint)
    (event-type uint)
    (severity uint)
    (measurement uint)
  )
  (let
    (
      (policy (unwrap! (map-get? policies policy-id) err-not-found))
      (event-id (+ (var-get event-nonce) u1))
      (trigger-met (>= measurement (get trigger-threshold policy)))
    )
    (asserts! (is-eq tx-sender (var-get oracle-address)) err-oracle-only)
    (asserts! (is-policy-active policy-id) err-policy-expired)
    (asserts! (is-eq event-type (get coverage-type policy)) err-unauthorized)
    
    ;; Record adverse event
    (map-set adverse-events event-id
      {
        policy-id: policy-id,
        event-type: event-type,
        severity: severity,
        detected-at: stacks-block-height,
        measurement: measurement,
        payout-triggered: trigger-met
      }
    )
    
    (var-set event-nonce event-id)
    
    (ok { event-id: event-id, trigger-met: trigger-met })
  )
)

;; Trigger automatic payout based on adverse event
(define-public (trigger-payout (policy-id uint) (event-id uint))
  (let
    (
      (policy (unwrap! (map-get? policies policy-id) err-not-found))
      (event (unwrap! (map-get? adverse-events event-id) err-not-found))
      (payout-amount (calculate-payout (get coverage-amount policy) (get severity event)))
      (farmer (get farmer policy))
      (farmer-statistics (unwrap! (map-get? farmer-stats farmer) err-not-found))
    )
    (asserts! (is-eq tx-sender (var-get oracle-address)) err-oracle-only)
    (asserts! (is-eq (get status policy) status-active) err-already-claimed)
    (asserts! (is-eq (get policy-id event) policy-id) err-unauthorized)
    (asserts! (get payout-triggered event) err-no-trigger)
    
    ;; Transfer payout to farmer
    (try! (as-contract (stx-transfer? payout-amount tx-sender farmer)))
    
    ;; Update policy status
    (map-set policies policy-id
      (merge policy {
        status: status-claimed,
        payout-amount: payout-amount
      })
    )
    
    ;; Update farmer statistics
    (map-set farmer-stats farmer
      (merge farmer-statistics {
        active-policies: (- (get active-policies farmer-statistics) u1),
        total-payouts: (+ (get total-payouts farmer-statistics) payout-amount)
      })
    )
    
    ;; Update global statistics
    (var-set total-payouts-made (+ (var-get total-payouts-made) payout-amount))
    
    (ok payout-amount)
  )
)

;; Cancel policy (owner only, refund premium)
(define-public (cancel-policy (policy-id uint))
  (let
    (
      (policy (unwrap! (map-get? policies policy-id) err-not-found))
      (farmer (get farmer policy))
      (premium (get premium-paid policy))
      (refund-amount (/ (* premium u90) u100)) ;; 90% refund
    )
    (asserts! (is-eq tx-sender farmer) err-unauthorized)
    (asserts! (is-eq (get status policy) status-active) err-policy-expired)
    
    ;; Refund premium (90%)
    (try! (as-contract (stx-transfer? refund-amount tx-sender farmer)))
    
    ;; Update policy status
    (map-set policies policy-id
      (merge policy { status: status-cancelled })
    )
    
    (ok refund-amount)
  )
)

;; Set oracle address (owner only)
(define-public (set-oracle-address (new-oracle principal))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (var-set oracle-address new-oracle)
    (ok true)
  )
)

;; Expire policy (anyone can call after end date)
(define-public (expire-policy (policy-id uint))
  (let
    (
      (policy (unwrap! (map-get? policies policy-id) err-not-found))
    )
    (asserts! (is-eq (get status policy) status-active) err-policy-expired)
    (asserts! (> stacks-block-height (get end-block policy)) err-policy-active)
    
    (ok (map-set policies policy-id
      (merge policy { status: status-expired })
    ))
  )
)

;; Read-Only Functions

(define-read-only (get-policy (policy-id uint))
  (map-get? policies policy-id)
)

(define-read-only (get-weather-data (policy-id uint) (data-id uint))
  (map-get? weather-data { policy-id: policy-id, data-id: data-id })
)

(define-read-only (get-adverse-event (event-id uint))
  (map-get? adverse-events event-id)
)

(define-read-only (get-farmer-statistics (farmer principal))
  (map-get? farmer-stats farmer)
)

(define-read-only (get-policy-count)
  (var-get policy-nonce)
)

(define-read-only (get-total-premiums)
  (var-get total-premiums-collected)
)

(define-read-only (get-total-payouts)
  (var-get total-payouts-made)
)

(define-read-only (get-oracle-address)
  (var-get oracle-address)
)

(define-read-only (check-policy-status (policy-id uint))
  (match (map-get? policies policy-id)
    policy
      (ok {
        status: (get status policy),
        is-active: (is-policy-active policy-id),
        blocks-remaining: (if (> (get end-block policy) stacks-block-height)
          (- (get end-block policy) stacks-block-height)
          u0
        ),
        coverage-amount: (get coverage-amount policy),
        payout-amount: (get payout-amount policy)
      })
    err-not-found
  )
)

(define-read-only (get-policy-weather-history (policy-id uint))
  (ok {
    policy-id: policy-id,
    data-count: (get-weather-data-count policy-id)
  })
)

