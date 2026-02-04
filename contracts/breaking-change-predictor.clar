;; title: breaking-change-predictor
;; version: 1.0.0
;; summary: Estimates upgrade difficulty before you update
;; description: Analyzes version changes and predicts potential breaking changes and upgrade complexity

;; constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u200))
(define-constant err-not-found (err u201))
(define-constant err-already-exists (err u202))
(define-constant err-invalid-version (err u203))
(define-constant err-unauthorized (err u204))
(define-constant err-invalid-difficulty (err u205))
(define-constant err-invalid-score (err u206))

;; Difficulty levels
(define-constant difficulty-low u1)
(define-constant difficulty-medium u2)
(define-constant difficulty-high u3)

;; Risk score thresholds
(define-constant low-risk-threshold u30)
(define-constant medium-risk-threshold u70)

;; data vars
(define-data-var total-predictions uint u0)
(define-data-var total-upgrades uint u0)
(define-data-var successful-predictions uint u0)
(define-data-var accuracy-rate uint u100)

;; data maps
(define-map package-metadata
  { package-name: (string-ascii 64) }
  {
    maintainer: principal,
    total-versions: uint,
    stability-score: uint,
    last-major-change: uint,
    breaking-change-history: uint
  }
)

(define-map version-analysis
  { package-name: (string-ascii 64), from-version: (string-ascii 32), to-version: (string-ascii 32) }
  {
    difficulty-level: uint,
    risk-score: uint,
    breaking-changes: uint,
    estimated-effort-hours: uint,
    analyzed-at: uint,
    analyzer: principal
  }
)

(define-map upgrade-history
  { package-name: (string-ascii 64), version: (string-ascii 32) }
  {
    upgrade-count: uint,
    success-rate: uint,
    average-time: uint,
    reported-issues: uint
  }
)

(define-map breaking-change-patterns
  { pattern-id: uint }
  {
    description: (string-ascii 128),
    severity: uint,
    frequency: uint,
    mitigation-complexity: uint
  }
)

(define-map prediction-feedback
  { package-name: (string-ascii 64), from-version: (string-ascii 32), to-version: (string-ascii 32), user: principal }
  {
    actual-difficulty: uint,
    actual-breaking-changes: uint,
    prediction-accurate: bool,
    feedback-timestamp: uint
  }
)

;; public functions

(define-public (register-package (package-name (string-ascii 64)) (stability-score uint))
  (let
    (
      (existing-package (map-get? package-metadata { package-name: package-name }))
    )
    (asserts! (is-none existing-package) err-already-exists)
    (asserts! (<= stability-score u100) err-invalid-score)
    
    (map-set package-metadata
      { package-name: package-name }
      {
        maintainer: tx-sender,
        total-versions: u0,
        stability-score: stability-score,
        last-major-change: stacks-block-height,
        breaking-change-history: u0
      }
    )
    (ok true)
  )
)

(define-public (predict-upgrade-difficulty
    (package-name (string-ascii 64))
    (from-version (string-ascii 32))
    (to-version (string-ascii 32))
  )
  (let
    (
      (package-data (unwrap! (map-get? package-metadata { package-name: package-name }) err-not-found))
      (version-diff (calculate-version-type from-version to-version))
      (base-difficulty (get-base-difficulty version-diff))
      (risk (calculate-risk-score package-data version-diff))
      (breaking-changes (estimate-breaking-changes version-diff (get stability-score package-data)))
      (effort (estimate-effort-hours base-difficulty breaking-changes))
    )
    (map-set version-analysis
      { package-name: package-name, from-version: from-version, to-version: to-version }
      {
        difficulty-level: base-difficulty,
        risk-score: risk,
        breaking-changes: breaking-changes,
        estimated-effort-hours: effort,
        analyzed-at: stacks-block-height,
        analyzer: tx-sender
      }
    )
    
    (var-set total-predictions (+ (var-get total-predictions) u1))
    (ok {
      difficulty: base-difficulty,
      risk: risk,
      breaking-changes: breaking-changes,
      effort-hours: effort
    })
  )
)

(define-public (record-upgrade-outcome
    (package-name (string-ascii 64))
    (from-version (string-ascii 32))
    (to-version (string-ascii 32))
    (actual-difficulty uint)
    (actual-breaking-changes uint)
    (success bool)
  )
  (let
    (
      (prediction (unwrap! (map-get? version-analysis { package-name: package-name, from-version: from-version, to-version: to-version }) err-not-found))
      (was-accurate (is-prediction-accurate (get difficulty-level prediction) actual-difficulty))
      (existing-history (default-to
        { upgrade-count: u0, success-rate: u100, average-time: u0, reported-issues: u0 }
        (map-get? upgrade-history { package-name: package-name, version: to-version })
      ))
    )
    (map-set prediction-feedback
      { package-name: package-name, from-version: from-version, to-version: to-version, user: tx-sender }
      {
        actual-difficulty: actual-difficulty,
        actual-breaking-changes: actual-breaking-changes,
        prediction-accurate: was-accurate,
        feedback-timestamp: stacks-block-height
      }
    )
    
    (map-set upgrade-history
      { package-name: package-name, version: to-version }
      {
        upgrade-count: (+ (get upgrade-count existing-history) u1),
        success-rate: (if success u100 u50),
        average-time: u0,
        reported-issues: (if success (get reported-issues existing-history) (+ (get reported-issues existing-history) u1))
      }
    )
    
    (var-set total-upgrades (+ (var-get total-upgrades) u1))
    (if was-accurate
      (var-set successful-predictions (+ (var-get successful-predictions) u1))
      true
    )
    (ok was-accurate)
  )
)

(define-public (update-package-stability
    (package-name (string-ascii 64))
    (new-stability-score uint)
  )
  (let
    (
      (package-data (unwrap! (map-get? package-metadata { package-name: package-name }) err-not-found))
    )
    (asserts! (is-eq tx-sender (get maintainer package-data)) err-unauthorized)
    (asserts! (<= new-stability-score u100) err-invalid-score)
    
    (map-set package-metadata
      { package-name: package-name }
      (merge package-data { stability-score: new-stability-score })
    )
    (ok true)
  )
)

(define-public (register-breaking-pattern
    (pattern-id uint)
    (description (string-ascii 128))
    (severity uint)
  )
  (begin
    (asserts! (<= severity u10) err-invalid-score)
    (map-set breaking-change-patterns
      { pattern-id: pattern-id }
      {
        description: description,
        severity: severity,
        frequency: u0,
        mitigation-complexity: severity
      }
    )
    (ok true)
  )
)

;; read only functions

(define-read-only (get-package-info (package-name (string-ascii 64)))
  (ok (map-get? package-metadata { package-name: package-name }))
)

(define-read-only (get-prediction
    (package-name (string-ascii 64))
    (from-version (string-ascii 32))
    (to-version (string-ascii 32))
  )
  (ok (map-get? version-analysis { package-name: package-name, from-version: from-version, to-version: to-version }))
)

(define-read-only (get-upgrade-history (package-name (string-ascii 64)) (version (string-ascii 32)))
  (ok (map-get? upgrade-history { package-name: package-name, version: version }))
)

(define-read-only (get-difficulty-label (difficulty uint))
  (ok
    (if (is-eq difficulty difficulty-low)
      "low"
      (if (is-eq difficulty difficulty-medium)
        "medium"
        "high"
      )
    )
  )
)

(define-read-only (get-risk-level (risk-score uint))
  (ok
    (if (<= risk-score low-risk-threshold)
      "low-risk"
      (if (<= risk-score medium-risk-threshold)
        "medium-risk"
        "high-risk"
      )
    )
  )
)

(define-read-only (get-prediction-accuracy)
  (ok (var-get accuracy-rate))
)

(define-read-only (get-total-predictions)
  (ok (var-get total-predictions))
)

(define-read-only (get-total-upgrades)
  (ok (var-get total-upgrades))
)

(define-read-only (get-breaking-pattern (pattern-id uint))
  (ok (map-get? breaking-change-patterns { pattern-id: pattern-id }))
)

;; private functions

(define-private (calculate-version-type (from-version (string-ascii 32)) (to-version (string-ascii 32)))
  (if (is-eq from-version to-version)
    u0
    (let
      (
        (first-char-from (unwrap-panic (element-at? from-version u0)))
        (first-char-to (unwrap-panic (element-at? to-version u0)))
      )
      (if (not (is-eq first-char-from first-char-to))
        u3
        u1
      )
    )
  )
)

(define-private (get-base-difficulty (version-type uint))
  (if (is-eq version-type u3)
    difficulty-high
    (if (is-eq version-type u2)
      difficulty-medium
      difficulty-low
    )
  )
)

(define-private (calculate-risk-score (package-data (tuple (maintainer principal) (total-versions uint) (stability-score uint) (last-major-change uint) (breaking-change-history uint))) (version-diff uint))
  (let
    (
      (stability (get stability-score package-data))
      (history (get breaking-change-history package-data))
      (base-risk (* version-diff u20))
      (stability-factor (- u100 stability))
      (history-factor (* history u5))
    )
    (if (> (+ base-risk stability-factor history-factor) u100)
      u100
      (+ base-risk (/ stability-factor u2))
    )
  )
)

(define-private (estimate-breaking-changes (version-diff uint) (stability uint))
  (if (is-eq version-diff u3)
    (if (< stability u50) u8 u5)
    (if (is-eq version-diff u2)
      (if (< stability u70) u3 u1)
      u0
    )
  )
)

(define-private (estimate-effort-hours (difficulty uint) (breaking-changes uint))
  (let
    (
      (base-hours (* difficulty u8))
      (change-hours (* breaking-changes u2))
    )
    (+ base-hours change-hours)
  )
)

(define-private (is-prediction-accurate (predicted uint) (actual uint))
  (or
    (is-eq predicted actual)
    (and (> predicted u0) (<= (abs-diff predicted actual) u1))
  )
)

(define-private (abs-diff (a uint) (b uint))
  (if (> a b)
    (- a b)
    (- b a)
  )
)

