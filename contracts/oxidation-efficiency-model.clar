;; title: oxidation-efficiency-model
;; version: 1.0.0
;; summary: Cover type, temp, moisture to oxidation % with uncertainty
;; description: Calculates methane oxidation efficiency based on environmental conditions

;; constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u200))
(define-constant err-invalid-cover-type (err u201))
(define-constant err-invalid-temperature (err u202))
(define-constant err-invalid-moisture (err u203))
(define-constant err-calculation-not-found (err u204))
(define-constant err-not-authorized (err u205))
(define-constant err-invalid-parameters (err u206))

;; Cover type constants (efficiency multipliers in basis points, 10000 = 100%)
(define-constant clay-cover-efficiency u8500)
(define-constant soil-cover-efficiency u7500)
(define-constant synthetic-cover-efficiency u9500)
(define-constant daily-cover-efficiency u5000)
(define-constant intermediate-cover-efficiency u6500)

;; Temperature ranges (in Celsius * 10 for precision)
(define-constant optimal-temp-min u150) ;; 15.0 C
(define-constant optimal-temp-max u300) ;; 30.0 C
(define-constant min-temp u0)   ;; 0 C
(define-constant max-temp u500) ;; 50 C

;; Moisture ranges (percentage * 10)
(define-constant optimal-moisture-min u250) ;; 25%
(define-constant optimal-moisture-max u450) ;; 45%
(define-constant max-moisture u1000) ;; 100%

;; Uncertainty factors (in basis points)
(define-constant base-uncertainty u500)  ;; 5% base uncertainty
(define-constant high-uncertainty u1500) ;; 15% high uncertainty

;; data vars
(define-data-var calculation-counter uint u0)
(define-data-var model-active bool true)
(define-data-var total-calculations uint u0)

;; data maps
;; Store oxidation efficiency calculations
(define-map efficiency-calculations
  { calculation-id: uint }
  {
    site-id: (string-ascii 64),
    cover-type: (string-ascii 32),
    temperature: uint,
    moisture: uint,
    oxidation-rate: uint,
    uncertainty: uint,
    timestamp: uint,
    calculator: principal
  }
)

;; Cover type definitions and parameters
(define-map cover-type-parameters
  { cover-type: (string-ascii 32) }
  {
    base-efficiency: uint,
    temp-sensitivity: uint,
    moisture-sensitivity: uint,
    description: (string-ascii 128)
  }
)

;; Site-specific historical data for improved accuracy
(define-map site-oxidation-history
  { site-id: (string-ascii 64) }
  {
    total-calculations: uint,
    average-oxidation: uint,
    min-oxidation: uint,
    max-oxidation: uint,
    last-update: uint
  }
)

;; Authorized calculators
(define-map authorized-calculators principal bool)

;; Environmental condition records
(define-map environmental-records
  { site-id: (string-ascii 64), timestamp: uint }
  {
    temperature: uint,
    moisture: uint,
    wind-speed: uint,
    atmospheric-pressure: uint
  }
)

;; public functions

;; Initialize cover type parameters
(define-public (initialize-cover-types)
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    
    (map-set cover-type-parameters
      { cover-type: "clay" }
      { base-efficiency: clay-cover-efficiency, temp-sensitivity: u50, moisture-sensitivity: u30, description: "Clay cover with high oxidation potential" }
    )
    (map-set cover-type-parameters
      { cover-type: "soil" }
      { base-efficiency: soil-cover-efficiency, temp-sensitivity: u60, moisture-sensitivity: u40, description: "Soil cover with moderate oxidation" }
    )
    (map-set cover-type-parameters
      { cover-type: "synthetic" }
      { base-efficiency: synthetic-cover-efficiency, temp-sensitivity: u20, moisture-sensitivity: u10, description: "Synthetic cover with high efficiency" }
    )
    (map-set cover-type-parameters
      { cover-type: "daily" }
      { base-efficiency: daily-cover-efficiency, temp-sensitivity: u80, moisture-sensitivity: u70, description: "Daily cover with lower oxidation" }
    )
    (map-set cover-type-parameters
      { cover-type: "intermediate" }
      { base-efficiency: intermediate-cover-efficiency, temp-sensitivity: u70, moisture-sensitivity: u50, description: "Intermediate cover material" }
    )
    
    (ok true)
  )
)

;; Add authorized calculator
(define-public (add-calculator (calculator principal))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (ok (map-set authorized-calculators calculator true))
  )
)

;; Calculate oxidation efficiency
(define-public (calculate-efficiency
  (site-id (string-ascii 64))
  (cover-type (string-ascii 32))
  (temperature uint)
  (moisture uint)
)
  (let
    (
      (calculation-id (+ (var-get calculation-counter) u1))
      (cover-params (unwrap! (map-get? cover-type-parameters { cover-type: cover-type }) err-invalid-cover-type))
      (base-eff (get base-efficiency cover-params))
      (temp-factor (calculate-temperature-factor temperature))
      (moisture-factor (calculate-moisture-factor moisture))
      (oxidation-rate (calculate-oxidation-rate base-eff temp-factor moisture-factor))
      (uncertainty (calculate-uncertainty temperature moisture))
    )
    ;; Validations
    (asserts! (var-get model-active) err-not-authorized)
    (asserts! (default-to false (map-get? authorized-calculators tx-sender)) err-not-authorized)
    (asserts! (<= temperature max-temp) err-invalid-temperature)
    (asserts! (<= moisture max-moisture) err-invalid-moisture)
    
    ;; Store calculation
    (map-set efficiency-calculations
      { calculation-id: calculation-id }
      {
        site-id: site-id,
        cover-type: cover-type,
        temperature: temperature,
        moisture: moisture,
        oxidation-rate: oxidation-rate,
        uncertainty: uncertainty,
        timestamp: stacks-block-height,
        calculator: tx-sender
      }
    )
    
    ;; Update counters
    (var-set calculation-counter calculation-id)
    (var-set total-calculations (+ (var-get total-calculations) u1))
    
    ;; Update site history
    (update-site-history site-id oxidation-rate)
    
    (ok { calculation-id: calculation-id, oxidation-rate: oxidation-rate, uncertainty: uncertainty })
  )
)

;; Toggle model active status
(define-public (set-model-status (active bool))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (ok (var-set model-active active))
  )
)

;; private functions

;; Calculate temperature adjustment factor
(define-private (calculate-temperature-factor (temperature uint))
  (if (and (>= temperature optimal-temp-min) (<= temperature optimal-temp-max))
    u10000  ;; 100% efficiency in optimal range
    (if (< temperature optimal-temp-min)
      (/ (* temperature u10000) optimal-temp-min)  ;; Linear decrease below optimal
      (/ (* (- max-temp temperature) u10000) (- max-temp optimal-temp-max))  ;; Linear decrease above optimal
    )
  )
)

;; Calculate moisture adjustment factor
(define-private (calculate-moisture-factor (moisture uint))
  (if (and (>= moisture optimal-moisture-min) (<= moisture optimal-moisture-max))
    u10000  ;; 100% efficiency in optimal range
    (if (< moisture optimal-moisture-min)
      (/ (* moisture u10000) optimal-moisture-min)  ;; Linear decrease below optimal
      (/ (* (- max-moisture moisture) u10000) (- max-moisture optimal-moisture-max))  ;; Linear decrease above optimal
    )
  )
)

;; Calculate final oxidation rate
(define-private (calculate-oxidation-rate (base-eff uint) (temp-factor uint) (moisture-factor uint))
  (/ (* (* base-eff temp-factor) moisture-factor) u100000000)  ;; Normalize from basis points
)

;; Calculate uncertainty based on conditions
(define-private (calculate-uncertainty (temperature uint) (moisture uint))
  (if (and 
        (>= temperature optimal-temp-min) 
        (<= temperature optimal-temp-max)
        (>= moisture optimal-moisture-min)
        (<= moisture optimal-moisture-max)
      )
    base-uncertainty
    high-uncertainty
  )
)

;; Update site oxidation history
(define-private (update-site-history (site-id (string-ascii 64)) (oxidation-rate uint))
  (match (map-get? site-oxidation-history { site-id: site-id })
    site-data
    (let
      (
        (current-total (get total-calculations site-data))
        (current-avg (get average-oxidation site-data))
        (current-min (get min-oxidation site-data))
        (current-max (get max-oxidation site-data))
        (new-total (+ current-total u1))
        (new-avg (/ (+ (* current-avg current-total) oxidation-rate) new-total))
        (new-min (if (< oxidation-rate current-min) oxidation-rate current-min))
        (new-max (if (> oxidation-rate current-max) oxidation-rate current-max))
      )
      (map-set site-oxidation-history
        { site-id: site-id }
        {
          total-calculations: new-total,
          average-oxidation: new-avg,
          min-oxidation: new-min,
          max-oxidation: new-max,
          last-update: stacks-block-height
        }
      )
    )
    ;; Initialize if no history exists
    (map-set site-oxidation-history
      { site-id: site-id }
      {
        total-calculations: u1,
        average-oxidation: oxidation-rate,
        min-oxidation: oxidation-rate,
        max-oxidation: oxidation-rate,
        last-update: stacks-block-height
      }
    )
  )
)

;; read only functions

;; Get calculation details
(define-read-only (get-calculation (calculation-id uint))
  (map-get? efficiency-calculations { calculation-id: calculation-id })
)

;; Get cover type parameters
(define-read-only (get-cover-parameters (cover-type (string-ascii 32)))
  (map-get? cover-type-parameters { cover-type: cover-type })
)

;; Get site oxidation history
(define-read-only (get-site-history (site-id (string-ascii 64)))
  (map-get? site-oxidation-history { site-id: site-id })
)

;; Check if calculator is authorized
(define-read-only (is-authorized-calculator (calculator principal))
  (default-to false (map-get? authorized-calculators calculator))
)

;; Get total calculations
(define-read-only (get-total-calculations)
  (ok (var-get total-calculations))
)

;; Get model status
(define-read-only (get-model-status)
  (ok (var-get model-active))
)

;; Get contract owner
(define-read-only (get-contract-owner)
  (ok contract-owner)
)

