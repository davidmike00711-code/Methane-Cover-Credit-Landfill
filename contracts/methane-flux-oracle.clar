;; title: methane-flux-oracle
;; version: 1.0.0
;; summary: Cavity ring-down and drone flux inversions with QA/QC
;; description: Validates and records methane flux measurements from sensor data

;; constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-invalid-measurement (err u101))
(define-constant err-measurement-exists (err u102))
(define-constant err-not-found (err u103))
(define-constant err-not-authorized (err u104))
(define-constant err-invalid-qaqc-score (err u105))
(define-constant err-measurement-failed-qaqc (err u106))

;; Minimum QA/QC score required (0-100 scale)
(define-constant min-qaqc-score u75)

;; Maximum allowed flux measurement (in kg CH4/day)
(define-constant max-flux-reading u100000)

;; data vars
(define-data-var measurement-counter uint u0)
(define-data-var total-validated-measurements uint u0)
(define-data-var oracle-active bool true)

;; data maps
;; Stores validated methane flux measurements
(define-map flux-measurements
  { measurement-id: uint }
  {
    site-id: (string-ascii 64),
    flux-value: uint,
    measurement-type: (string-ascii 32),
    qaqc-score: uint,
    timestamp: uint,
    validator: principal,
    is-validated: bool
  }
)

;; Authorized validators who can submit measurements
(define-map authorized-validators principal bool)

;; Site information for tracking multiple landfill locations
(define-map site-info
  { site-id: (string-ascii 64) }
  {
    location: (string-ascii 128),
    total-measurements: uint,
    average-flux: uint,
    last-measurement: uint,
    is-active: bool
  }
)

;; Daily aggregated flux data
(define-map daily-flux-aggregate
  { site-id: (string-ascii 64), day: uint }
  {
    total-flux: uint,
    measurement-count: uint,
    average-flux: uint
  }
)

;; QA/QC validation logs
(define-map qaqc-logs
  { measurement-id: uint }
  {
    validation-method: (string-ascii 64),
    calibration-status: bool,
    environmental-factors: (string-ascii 128),
    passed: bool
  }
)

;; public functions

;; Initialize a new site
(define-public (register-site (site-id (string-ascii 64)) (location (string-ascii 128)))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (ok (map-set site-info
      { site-id: site-id }
      {
        location: location,
        total-measurements: u0,
        average-flux: u0,
        last-measurement: u0,
        is-active: true
      }
    ))
  )
)

;; Add authorized validator
(define-public (add-validator (validator principal))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (ok (map-set authorized-validators validator true))
  )
)

;; Remove validator authorization
(define-public (remove-validator (validator principal))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (ok (map-delete authorized-validators validator))
  )
)

;; Submit a new flux measurement with QA/QC validation
(define-public (submit-measurement 
  (site-id (string-ascii 64))
  (flux-value uint)
  (measurement-type (string-ascii 32))
  (qaqc-score uint)
  (validation-method (string-ascii 64))
  (calibration-status bool)
  (environmental-factors (string-ascii 128))
)
  (let
    (
      (measurement-id (+ (var-get measurement-counter) u1))
      (current-block stacks-block-height)
    )
    ;; Validations
    (asserts! (var-get oracle-active) err-not-authorized)
    (asserts! (default-to false (map-get? authorized-validators tx-sender)) err-not-authorized)
    (asserts! (<= flux-value max-flux-reading) err-invalid-measurement)
    (asserts! (<= qaqc-score u100) err-invalid-qaqc-score)
    (asserts! (>= qaqc-score min-qaqc-score) err-measurement-failed-qaqc)
    
    ;; Store measurement
    (map-set flux-measurements
      { measurement-id: measurement-id }
      {
        site-id: site-id,
        flux-value: flux-value,
        measurement-type: measurement-type,
        qaqc-score: qaqc-score,
        timestamp: current-block,
        validator: tx-sender,
        is-validated: true
      }
    )
    
    ;; Store QA/QC log
    (map-set qaqc-logs
      { measurement-id: measurement-id }
      {
        validation-method: validation-method,
        calibration-status: calibration-status,
        environmental-factors: environmental-factors,
        passed: true
      }
    )
    
    ;; Update counters
    (var-set measurement-counter measurement-id)
    (var-set total-validated-measurements (+ (var-get total-validated-measurements) u1))
    
    ;; Update site info
    (update-site-statistics site-id flux-value current-block)
    
    (ok measurement-id)
  )
)

;; Toggle oracle active status
(define-public (set-oracle-status (active bool))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (ok (var-set oracle-active active))
  )
)

;; Update site statistics after measurement
(define-private (update-site-statistics (site-id (string-ascii 64)) (flux-value uint) (timestamp uint))
  (let
    (
      (site-data (unwrap! (map-get? site-info { site-id: site-id }) false))
      (current-total (get total-measurements site-data))
      (current-avg (get average-flux site-data))
      (new-total (+ current-total u1))
      (new-avg (/ (+ (* current-avg current-total) flux-value) new-total))
    )
    (map-set site-info
      { site-id: site-id }
      {
        location: (get location site-data),
        total-measurements: new-total,
        average-flux: new-avg,
        last-measurement: timestamp,
        is-active: (get is-active site-data)
      }
    )
  )
)

;; read only functions

;; Get measurement details
(define-read-only (get-measurement (measurement-id uint))
  (map-get? flux-measurements { measurement-id: measurement-id })
)

;; Get QA/QC log for a measurement
(define-read-only (get-qaqc-log (measurement-id uint))
  (map-get? qaqc-logs { measurement-id: measurement-id })
)

;; Get site information
(define-read-only (get-site-info (site-id (string-ascii 64)))
  (map-get? site-info { site-id: site-id })
)

;; Check if validator is authorized
(define-read-only (is-authorized-validator (validator principal))
  (default-to false (map-get? authorized-validators validator))
)

;; Get total validated measurements
(define-read-only (get-total-measurements)
  (ok (var-get total-validated-measurements))
)

;; Get current measurement counter
(define-read-only (get-measurement-counter)
  (ok (var-get measurement-counter))
)

;; Check oracle status
(define-read-only (get-oracle-status)
  (ok (var-get oracle-active))
)

;; Get contract owner
(define-read-only (get-contract-owner)
  (ok contract-owner)
)

