;; title: payout-curve
;; version: 1.0.0
;; summary: Tiered rewards per tCO2e reduced, bonus for continuous uptime
;; description: Manages carbon credit distribution with tiered rewards and uptime bonuses

;; constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u300))
(define-constant err-invalid-amount (err u301))
(define-constant err-credit-not-found (err u302))
(define-constant err-already-claimed (err u303))
(define-constant err-not-authorized (err u304))
(define-constant err-insufficient-balance (err u305))
(define-constant err-invalid-tier (err u306))
(define-constant err-uptime-too-low (err u307))

;; Tier thresholds (in tCO2e * 100 for precision)
(define-constant tier1-threshold u0)      ;; 0+ tCO2e
(define-constant tier2-threshold u10000)  ;; 100+ tCO2e
(define-constant tier3-threshold u50000)  ;; 500+ tCO2e
(define-constant tier4-threshold u100000) ;; 1000+ tCO2e
(define-constant tier5-threshold u250000) ;; 2500+ tCO2e

;; Reward rates per tCO2e (in micro-credits, 1000000 = 1 credit)
(define-constant tier1-rate u1000000)  ;; 1.0 credit per tCO2e
(define-constant tier2-rate u1200000)  ;; 1.2 credits per tCO2e
(define-constant tier3-rate u1500000)  ;; 1.5 credits per tCO2e
(define-constant tier4-rate u2000000)  ;; 2.0 credits per tCO2e
(define-constant tier5-rate u2500000)  ;; 2.5 credits per tCO2e

;; Uptime bonus thresholds (in percentage * 10)
(define-constant uptime-threshold-bronze u900)  ;; 90%
(define-constant uptime-threshold-silver u950)  ;; 95%
(define-constant uptime-threshold-gold u990)    ;; 99%

;; Uptime bonus multipliers (in basis points, 10000 = 100%)
(define-constant uptime-bonus-bronze u500)   ;; 5% bonus
(define-constant uptime-bonus-silver u1000)  ;; 10% bonus
(define-constant uptime-bonus-gold u1500)    ;; 15% bonus

;; Minimum uptime for eligibility
(define-constant min-uptime-required u800)  ;; 80%

;; data vars
(define-data-var credit-counter uint u0)
(define-data-var total-credits-issued uint u0)
(define-data-var total-co2e-reduced uint u0)
(define-data-var payout-active bool true)

;; data maps
;; Carbon credit registry
(define-map carbon-credits
  { credit-id: uint }
  {
    site-id: (string-ascii 64),
    co2e-amount: uint,
    credit-amount: uint,
    tier: uint,
    uptime-percentage: uint,
    uptime-bonus: uint,
    timestamp: uint,
    recipient: principal,
    is-claimed: bool
  }
)

;; Site performance tracking
(define-map site-performance
  { site-id: (string-ascii 64) }
  {
    total-co2e-reduced: uint,
    total-credits-earned: uint,
    current-tier: uint,
    total-claims: uint,
    average-uptime: uint,
    last-claim: uint
  }
)

;; Uptime tracking per site
(define-map site-uptime-records
  { site-id: (string-ascii 64), period: uint }
  {
    operational-time: uint,
    total-time: uint,
    uptime-percentage: uint
  }
)

;; Authorized credit issuers
(define-map authorized-issuers principal bool)

;; Credit balance per recipient
(define-map credit-balances principal uint)

;; Tier statistics
(define-map tier-stats
  { tier: uint }
  {
    total-credits: uint,
    total-recipients: uint,
    total-co2e: uint
  }
)

;; public functions

;; Add authorized issuer
(define-public (add-issuer (issuer principal))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (ok (map-set authorized-issuers issuer true))
  )
)

;; Remove issuer authorization
(define-public (remove-issuer (issuer principal))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (ok (map-delete authorized-issuers issuer))
  )
)

;; Issue carbon credits based on CO2e reduction
(define-public (issue-credits
  (site-id (string-ascii 64))
  (co2e-amount uint)
  (uptime-percentage uint)
  (recipient principal)
)
  (let
    (
      (credit-id (+ (var-get credit-counter) u1))
      (site-perf (default-to 
        { total-co2e-reduced: u0, total-credits-earned: u0, current-tier: u1, total-claims: u0, average-uptime: u0, last-claim: u0 }
        (map-get? site-performance { site-id: site-id })
      ))
      (cumulative-co2e (+ (get total-co2e-reduced site-perf) co2e-amount))
      (tier (determine-tier cumulative-co2e))
      (base-credits (calculate-base-credits co2e-amount tier))
      (uptime-bonus-amount (calculate-uptime-bonus base-credits uptime-percentage))
      (total-credits (+ base-credits uptime-bonus-amount))
    )
    ;; Validations
    (asserts! (var-get payout-active) err-not-authorized)
    (asserts! (default-to false (map-get? authorized-issuers tx-sender)) err-not-authorized)
    (asserts! (> co2e-amount u0) err-invalid-amount)
    (asserts! (<= uptime-percentage u1000) err-invalid-amount)
    (asserts! (>= uptime-percentage min-uptime-required) err-uptime-too-low)
    
    ;; Store credit record
    (map-set carbon-credits
      { credit-id: credit-id }
      {
        site-id: site-id,
        co2e-amount: co2e-amount,
        credit-amount: total-credits,
        tier: tier,
        uptime-percentage: uptime-percentage,
        uptime-bonus: uptime-bonus-amount,
        timestamp: stacks-block-height,
        recipient: recipient,
        is-claimed: false
      }
    )
    
    ;; Update site performance
    (map-set site-performance
      { site-id: site-id }
      {
        total-co2e-reduced: cumulative-co2e,
        total-credits-earned: (+ (get total-credits-earned site-perf) total-credits),
        current-tier: tier,
        total-claims: (+ (get total-claims site-perf) u1),
        average-uptime: (calculate-average-uptime (get average-uptime site-perf) (get total-claims site-perf) uptime-percentage),
        last-claim: stacks-block-height
      }
    )
    
    ;; Update recipient balance
    (map-set credit-balances
      recipient
      (+ (default-to u0 (map-get? credit-balances recipient)) total-credits)
    )
    
    ;; Update global counters
    (var-set credit-counter credit-id)
    (var-set total-credits-issued (+ (var-get total-credits-issued) total-credits))
    (var-set total-co2e-reduced (+ (var-get total-co2e-reduced) co2e-amount))
    
    ;; Update tier statistics
    (update-tier-stats tier total-credits co2e-amount)
    
    (ok { credit-id: credit-id, credits-issued: total-credits, tier: tier, uptime-bonus: uptime-bonus-amount })
  )
)

;; Claim credits (mark as claimed)
(define-public (claim-credit (credit-id uint))
  (let
    (
      (credit-data (unwrap! (map-get? carbon-credits { credit-id: credit-id }) err-credit-not-found))
    )
    (asserts! (is-eq tx-sender (get recipient credit-data)) err-not-authorized)
    (asserts! (not (get is-claimed credit-data)) err-already-claimed)
    
    (ok (map-set carbon-credits
      { credit-id: credit-id }
      (merge credit-data { is-claimed: true })
    ))
  )
)

;; Toggle payout active status
(define-public (set-payout-status (active bool))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (ok (var-set payout-active active))
  )
)

;; private functions

;; Determine tier based on cumulative CO2e reduction
(define-private (determine-tier (co2e-amount uint))
  (if (>= co2e-amount tier5-threshold)
    u5
    (if (>= co2e-amount tier4-threshold)
      u4
      (if (>= co2e-amount tier3-threshold)
        u3
        (if (>= co2e-amount tier2-threshold)
          u2
          u1
        )
      )
    )
  )
)

;; Get rate for tier
(define-private (get-tier-rate (tier uint))
  (if (is-eq tier u5)
    tier5-rate
    (if (is-eq tier u4)
      tier4-rate
      (if (is-eq tier u3)
        tier3-rate
        (if (is-eq tier u2)
          tier2-rate
          tier1-rate
        )
      )
    )
  )
)

;; Calculate base credits without bonuses
(define-private (calculate-base-credits (co2e-amount uint) (tier uint))
  (let
    (
      (rate (get-tier-rate tier))
    )
    (/ (* co2e-amount rate) u100)  ;; Divide by 100 to account for CO2e precision
  )
)

;; Calculate uptime bonus amount
(define-private (calculate-uptime-bonus (base-credits uint) (uptime-percentage uint))
  (let
    (
      (bonus-multiplier (get-uptime-bonus-multiplier uptime-percentage))
    )
    (/ (* base-credits bonus-multiplier) u10000)  ;; Convert from basis points
  )
)

;; Get uptime bonus multiplier based on uptime percentage
(define-private (get-uptime-bonus-multiplier (uptime-percentage uint))
  (if (>= uptime-percentage uptime-threshold-gold)
    uptime-bonus-gold
    (if (>= uptime-percentage uptime-threshold-silver)
      uptime-bonus-silver
      (if (>= uptime-percentage uptime-threshold-bronze)
        uptime-bonus-bronze
        u0
      )
    )
  )
)

;; Calculate running average uptime
(define-private (calculate-average-uptime (current-avg uint) (total-claims uint) (new-uptime uint))
  (if (is-eq total-claims u0)
    new-uptime
    (/ (+ (* current-avg total-claims) new-uptime) (+ total-claims u1))
  )
)

;; Update tier statistics
(define-private (update-tier-stats (tier uint) (credits uint) (co2e uint))
  (let
    (
      (current-stats (default-to 
        { total-credits: u0, total-recipients: u0, total-co2e: u0 }
        (map-get? tier-stats { tier: tier })
      ))
    )
    (map-set tier-stats
      { tier: tier }
      {
        total-credits: (+ (get total-credits current-stats) credits),
        total-recipients: (+ (get total-recipients current-stats) u1),
        total-co2e: (+ (get total-co2e current-stats) co2e)
      }
    )
  )
)

;; read only functions

;; Get credit details
(define-read-only (get-credit (credit-id uint))
  (map-get? carbon-credits { credit-id: credit-id })
)

;; Get site performance
(define-read-only (get-site-performance (site-id (string-ascii 64)))
  (map-get? site-performance { site-id: site-id })
)

;; Get credit balance
(define-read-only (get-balance (account principal))
  (ok (default-to u0 (map-get? credit-balances account)))
)

;; Get tier statistics
(define-read-only (get-tier-statistics (tier uint))
  (map-get? tier-stats { tier: tier })
)

;; Check if issuer is authorized
(define-read-only (is-authorized-issuer (issuer principal))
  (default-to false (map-get? authorized-issuers issuer))
)

;; Get total credits issued
(define-read-only (get-total-credits-issued)
  (ok (var-get total-credits-issued))
)

;; Get total CO2e reduced
(define-read-only (get-total-co2e-reduced)
  (ok (var-get total-co2e-reduced))
)

;; Get payout status
(define-read-only (get-payout-status)
  (ok (var-get payout-active))
)

;; Get contract owner
(define-read-only (get-contract-owner)
  (ok contract-owner)
)

;; Calculate potential credits (preview)
(define-read-only (preview-credits (co2e-amount uint) (current-total-co2e uint) (uptime-percentage uint))
  (let
    (
      (cumulative (+ current-total-co2e co2e-amount))
      (tier (determine-tier cumulative))
      (base (calculate-base-credits co2e-amount tier))
      (bonus (calculate-uptime-bonus base uptime-percentage))
    )
    (ok { base-credits: base, uptime-bonus: bonus, total-credits: (+ base bonus), tier: tier })
  )
)

