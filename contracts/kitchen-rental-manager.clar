;; title: kitchen-rental-manager
;; version: 1.0.0
;; summary: Commercial kitchen rental management system
;; description: Manage kitchen reservations, verify food licenses, coordinate access, track usage hours, and ensure health compliance

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u400))
(define-constant err-not-found (err u401))
(define-constant err-unauthorized (err u402))
(define-constant err-invalid-time (err u403))
(define-constant err-kitchen-unavailable (err u404))
(define-constant err-license-expired (err u405))
(define-constant err-reservation-conflict (err u406))
(define-constant err-invalid-status (err u407))
(define-constant err-compliance-violation (err u408))
(define-constant err-insufficient-deposit (err u409))

;; Data Variables
(define-data-var kitchen-id-nonce uint u0)
(define-data-var reservation-id-nonce uint u0)
(define-data-var inspection-id-nonce uint u0)

;; Data Maps
(define-map kitchens
  { kitchen-id: uint }
  {
    name: (string-ascii 100),
    location: (string-ascii 150),
    hourly-rate: uint,
    capacity: uint,
    equipment-list: (string-ascii 300),
    status: (string-ascii 20),
    owner: principal,
    last-inspection: uint,
    compliance-rating: uint
  }
)

(define-map reservations
  { reservation-id: uint }
  {
    kitchen-id: uint,
    renter: principal,
    start-time: uint,
    end-time: uint,
    total-cost: uint,
    deposit: uint,
    status: (string-ascii 20),
    created-at: uint,
    checked-in: bool,
    checked-out: bool
  }
)

(define-map food-licenses
  { holder: principal }
  {
    license-number: (string-ascii 50),
    issued-date: uint,
    expiry-date: uint,
    license-type: (string-ascii 50),
    issuing-authority: (string-ascii 100),
    verified: bool
  }
)

(define-map access-keys
  { kitchen-id: uint, renter: principal }
  {
    active: bool,
    valid-from: uint,
    valid-until: uint,
    access-code: (string-ascii 20)
  }
)

(define-map usage-records
  { reservation-id: uint }
  {
    actual-start: uint,
    actual-end: uint,
    hours-used: uint,
    equipment-used: (string-ascii 200),
    cleaning-verified: bool,
    damage-reported: bool
  }
)

(define-map health-inspections
  { inspection-id: uint }
  {
    kitchen-id: uint,
    inspector: principal,
    inspection-date: uint,
    compliance-score: uint,
    violations: (string-ascii 300),
    follow-up-required: bool,
    passed: bool
  }
)

(define-map authorized-inspectors
  { inspector: principal }
  { authorized: bool, certification: (string-ascii 100) }
)

;; Private Functions
(define-private (is-kitchen-owner (kitchen-id uint) (caller principal))
  (match (map-get? kitchens { kitchen-id: kitchen-id })
    kitchen (is-eq (get owner kitchen) caller)
    false
  )
)

(define-private (is-license-valid (holder principal))
  (match (map-get? food-licenses { holder: holder })
    license (and
      (get verified license)
      (> (get expiry-date license) block-height)
    )
    false
  )
)

(define-private (check-time-conflict (kitchen-id uint) (start-time uint) (end-time uint))
  ;; Simplified conflict check - in production would iterate through existing reservations
  (and (> end-time start-time) (> start-time block-height))
)

(define-private (calculate-rental-cost (kitchen-id uint) (hours uint))
  (match (map-get? kitchens { kitchen-id: kitchen-id })
    kitchen (* (get hourly-rate kitchen) hours)
    u0
  )
)

;; Public Functions

;; Register a commercial kitchen
(define-public (register-kitchen (name (string-ascii 100)) (location (string-ascii 150)) (hourly-rate uint) (capacity uint) (equipment-list (string-ascii 300)))
  (let
    (
      (new-kitchen-id (+ (var-get kitchen-id-nonce) u1))
    )
    (map-set kitchens
      { kitchen-id: new-kitchen-id }
      {
        name: name,
        location: location,
        hourly-rate: hourly-rate,
        capacity: capacity,
        equipment-list: equipment-list,
        status: "available",
        owner: tx-sender,
        last-inspection: u0,
        compliance-rating: u0
      }
    )
    (var-set kitchen-id-nonce new-kitchen-id)
    (ok new-kitchen-id)
  )
)

;; Submit food handler license
(define-public (submit-license (license-number (string-ascii 50)) (license-type (string-ascii 50)) (issuing-authority (string-ascii 100)) (expiry-date uint))
  (begin
    (asserts! (> expiry-date block-height) err-license-expired)
    (map-set food-licenses
      { holder: tx-sender }
      {
        license-number: license-number,
        issued-date: block-height,
        expiry-date: expiry-date,
        license-type: license-type,
        issuing-authority: issuing-authority,
        verified: false
      }
    )
    (ok true)
  )
)

;; Verify a food license
(define-public (verify-license (holder principal))
  (let
    (
      (license (unwrap! (map-get? food-licenses { holder: holder }) err-not-found))
    )
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (map-set food-licenses
      { holder: holder }
      (merge license { verified: true })
    )
    (ok true)
  )
)

;; Reserve kitchen time
(define-public (reserve-kitchen (kitchen-id uint) (start-time uint) (end-time uint))
  (let
    (
      (new-reservation-id (+ (var-get reservation-id-nonce) u1))
      (kitchen (unwrap! (map-get? kitchens { kitchen-id: kitchen-id }) err-not-found))
      (hours (/ (- end-time start-time) u60))
      (cost (calculate-rental-cost kitchen-id hours))
      (deposit (/ cost u2))
    )
    (asserts! (is-license-valid tx-sender) err-license-expired)
    (asserts! (is-eq (get status kitchen) "available") err-kitchen-unavailable)
    (asserts! (check-time-conflict kitchen-id start-time end-time) err-reservation-conflict)
    
    (map-set reservations
      { reservation-id: new-reservation-id }
      {
        kitchen-id: kitchen-id,
        renter: tx-sender,
        start-time: start-time,
        end-time: end-time,
        total-cost: cost,
        deposit: deposit,
        status: "confirmed",
        created-at: block-height,
        checked-in: false,
        checked-out: false
      }
    )
    (var-set reservation-id-nonce new-reservation-id)
    (ok new-reservation-id)
  )
)

;; Check in to reservation
(define-public (check-in (reservation-id uint))
  (let
    (
      (reservation (unwrap! (map-get? reservations { reservation-id: reservation-id }) err-not-found))
    )
    (asserts! (is-eq (get renter reservation) tx-sender) err-unauthorized)
    (asserts! (is-eq (get status reservation) "confirmed") err-invalid-status)
    (asserts! (>= block-height (get start-time reservation)) err-invalid-time)
    
    (map-set reservations
      { reservation-id: reservation-id }
      (merge reservation { checked-in: true, status: "in-use" })
    )
    (ok true)
  )
)

;; Check out from reservation
(define-public (check-out (reservation-id uint) (equipment-used (string-ascii 200)))
  (let
    (
      (reservation (unwrap! (map-get? reservations { reservation-id: reservation-id }) err-not-found))
    )
    (asserts! (is-eq (get renter reservation) tx-sender) err-unauthorized)
    (asserts! (get checked-in reservation) err-invalid-status)
    
    (map-set reservations
      { reservation-id: reservation-id }
      (merge reservation { checked-out: true, status: "completed" })
    )
    (map-set usage-records
      { reservation-id: reservation-id }
      {
        actual-start: (get start-time reservation),
        actual-end: block-height,
        hours-used: (/ (- block-height (get start-time reservation)) u60),
        equipment-used: equipment-used,
        cleaning-verified: false,
        damage-reported: false
      }
    )
    (ok true)
  )
)

;; Grant temporary access
(define-public (grant-access (kitchen-id uint) (renter principal) (reservation-id uint))
  (let
    (
      (reservation (unwrap! (map-get? reservations { reservation-id: reservation-id }) err-not-found))
    )
    (asserts! (is-kitchen-owner kitchen-id tx-sender) err-unauthorized)
    (asserts! (is-eq (get status reservation) "confirmed") err-invalid-status)
    
    (map-set access-keys
      { kitchen-id: kitchen-id, renter: renter }
      {
        active: true,
        valid-from: (get start-time reservation),
        valid-until: (get end-time reservation),
        access-code: "TEMP-ACCESS"
      }
    )
    (ok true)
  )
)

;; Conduct health inspection
(define-public (conduct-inspection (kitchen-id uint) (compliance-score uint) (violations (string-ascii 300)) (passed bool))
  (let
    (
      (new-inspection-id (+ (var-get inspection-id-nonce) u1))
      (kitchen (unwrap! (map-get? kitchens { kitchen-id: kitchen-id }) err-not-found))
    )
    (asserts! (default-to false (get authorized (map-get? authorized-inspectors { inspector: tx-sender }))) err-unauthorized)
    (asserts! (<= compliance-score u100) err-compliance-violation)
    
    (map-set health-inspections
      { inspection-id: new-inspection-id }
      {
        kitchen-id: kitchen-id,
        inspector: tx-sender,
        inspection-date: block-height,
        compliance-score: compliance-score,
        violations: violations,
        follow-up-required: (not passed),
        passed: passed
      }
    )
    (map-set kitchens
      { kitchen-id: kitchen-id }
      (merge kitchen {
        last-inspection: block-height,
        compliance-rating: compliance-score,
        status: (if passed "available" "suspended")
      })
    )
    (var-set inspection-id-nonce new-inspection-id)
    (ok new-inspection-id)
  )
)

;; Update kitchen availability
(define-public (update-kitchen-status (kitchen-id uint) (new-status (string-ascii 20)))
  (let
    (
      (kitchen (unwrap! (map-get? kitchens { kitchen-id: kitchen-id }) err-not-found))
    )
    (asserts! (is-kitchen-owner kitchen-id tx-sender) err-unauthorized)
    (map-set kitchens
      { kitchen-id: kitchen-id }
      (merge kitchen { status: new-status })
    )
    (ok true)
  )
)

;; Authorize health inspector
(define-public (authorize-inspector (inspector principal) (certification (string-ascii 100)))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (map-set authorized-inspectors
      { inspector: inspector }
      { authorized: true, certification: certification }
    )
    (ok true)
  )
)

;; Read-Only Functions

(define-read-only (get-kitchen (kitchen-id uint))
  (map-get? kitchens { kitchen-id: kitchen-id })
)

(define-read-only (get-reservation (reservation-id uint))
  (map-get? reservations { reservation-id: reservation-id })
)

(define-read-only (get-license (holder principal))
  (map-get? food-licenses { holder: holder })
)

(define-read-only (check-access (kitchen-id uint) (renter principal))
  (match (map-get? access-keys { kitchen-id: kitchen-id, renter: renter })
    access (ok (and 
      (get active access)
      (>= block-height (get valid-from access))
      (<= block-height (get valid-until access))
    ))
    (ok false)
  )
)

(define-read-only (get-usage-record (reservation-id uint))
  (map-get? usage-records { reservation-id: reservation-id })
)

(define-read-only (get-inspection (inspection-id uint))
  (map-get? health-inspections { inspection-id: inspection-id })
)

(define-read-only (is-license-current (holder principal))
  (ok (is-license-valid holder))
)

(define-read-only (get-kitchen-compliance (kitchen-id uint))
  (match (map-get? kitchens { kitchen-id: kitchen-id })
    kitchen (ok {
      rating: (get compliance-rating kitchen),
      last-inspection: (get last-inspection kitchen),
      status: (get status kitchen)
    })
    err-not-found
  )
)
