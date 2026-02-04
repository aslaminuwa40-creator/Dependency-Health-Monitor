;; title: stale-package-alerter
;; version: 1.0.0
;; summary: Weekly digest of outdated dependencies
;; description: Tracks package staleness and generates automated alerts for outdated dependencies

;; constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-not-found (err u101))
(define-constant err-already-exists (err u102))
(define-constant err-invalid-version (err u103))
(define-constant err-unauthorized (err u104))
(define-constant err-invalid-threshold (err u105))

;; Staleness thresholds in blocks (approximate days)
(define-constant fresh-threshold u4320)       ;; ~30 days
(define-constant warning-threshold u12960)    ;; ~90 days
(define-constant stale-threshold u25920)      ;; ~180 days

;; data vars
(define-data-var total-dependencies uint u0)
(define-data-var total-projects uint u0)
(define-data-var alert-counter uint u0)
(define-data-var last-digest-block uint u0)
(define-data-var digest-frequency uint u1008) ;; ~7 days in blocks

;; data maps
(define-map dependencies
  { project-id: (string-ascii 64), package-name: (string-ascii 64) }
  {
    current-version: (string-ascii 32),
    latest-version: (string-ascii 32),
    last-updated: uint,
    staleness-score: uint,
    maintainer: principal,
    is-critical: bool
  }
)

(define-map project-registry
  { project-id: (string-ascii 64) }
  {
    owner: principal,
    package-count: uint,
    created-at: uint,
    last-checked: uint
  }
)

(define-map alert-subscriptions
  { subscriber: principal, project-id: (string-ascii 64) }
  { enabled: bool, notification-threshold: uint }
)

(define-map dependency-history
  { project-id: (string-ascii 64), package-name: (string-ascii 64), version: (string-ascii 32) }
  { installed-at: uint, updated-at: uint }
)

(define-map weekly-digest
  { week-number: uint, project-id: (string-ascii 64) }
  { stale-count: uint, critical-count: uint, generated-at: uint }
)

;; public functions

(define-public (register-project (project-id (string-ascii 64)))
  (let
    (
      (existing-project (map-get? project-registry { project-id: project-id }))
    )
    (asserts! (is-none existing-project) err-already-exists)
    (map-set project-registry
      { project-id: project-id }
      {
        owner: tx-sender,
        package-count: u0,
        created-at: stacks-block-height,
        last-checked: stacks-block-height
      }
    )
    (var-set total-projects (+ (var-get total-projects) u1))
    (ok true)
  )
)

(define-public (register-dependency
    (project-id (string-ascii 64))
    (package-name (string-ascii 64))
    (current-version (string-ascii 32))
    (latest-version (string-ascii 32))
    (is-critical bool)
  )
  (let
    (
      (project-data (unwrap! (map-get? project-registry { project-id: project-id }) err-not-found))
      (existing-dep (map-get? dependencies { project-id: project-id, package-name: package-name }))
      (staleness (calculate-staleness-internal current-version latest-version))
    )
    (asserts! (is-eq tx-sender (get owner project-data)) err-unauthorized)
    (asserts! (is-none existing-dep) err-already-exists)
    
    (map-set dependencies
      { project-id: project-id, package-name: package-name }
      {
        current-version: current-version,
        latest-version: latest-version,
        last-updated: stacks-block-height,
        staleness-score: staleness,
        maintainer: tx-sender,
        is-critical: is-critical
      }
    )
    
    (map-set dependency-history
      { project-id: project-id, package-name: package-name, version: current-version }
      { installed-at: stacks-block-height, updated-at: stacks-block-height }
    )
    
    (map-set project-registry
      { project-id: project-id }
      (merge project-data { package-count: (+ (get package-count project-data) u1) })
    )
    
    (var-set total-dependencies (+ (var-get total-dependencies) u1))
    (ok true)
  )
)

(define-public (update-dependency
    (project-id (string-ascii 64))
    (package-name (string-ascii 64))
    (new-version (string-ascii 32))
    (latest-version (string-ascii 32))
  )
  (let
    (
      (dep-data (unwrap! (map-get? dependencies { project-id: project-id, package-name: package-name }) err-not-found))
      (staleness (calculate-staleness-internal new-version latest-version))
    )
    (asserts! (is-eq tx-sender (get maintainer dep-data)) err-unauthorized)
    
    (map-set dependencies
      { project-id: project-id, package-name: package-name }
      (merge dep-data {
        current-version: new-version,
        latest-version: latest-version,
        last-updated: stacks-block-height,
        staleness-score: staleness
      })
    )
    
    (map-set dependency-history
      { project-id: project-id, package-name: package-name, version: new-version }
      { installed-at: stacks-block-height, updated-at: stacks-block-height }
    )
    
    (ok true)
  )
)

(define-public (subscribe-to-alerts
    (project-id (string-ascii 64))
    (notification-threshold uint)
  )
  (begin
    (asserts! (<= notification-threshold u100) err-invalid-threshold)
    (map-set alert-subscriptions
      { subscriber: tx-sender, project-id: project-id }
      { enabled: true, notification-threshold: notification-threshold }
    )
    (ok true)
  )
)

(define-public (unsubscribe-from-alerts (project-id (string-ascii 64)))
  (let
    (
      (subscription (unwrap! (map-get? alert-subscriptions { subscriber: tx-sender, project-id: project-id }) err-not-found))
    )
    (map-set alert-subscriptions
      { subscriber: tx-sender, project-id: project-id }
      (merge subscription { enabled: false })
    )
    (ok true)
  )
)

(define-public (generate-weekly-digest (project-id (string-ascii 64)))
  (let
    (
      (project-data (unwrap! (map-get? project-registry { project-id: project-id }) err-not-found))
      (current-week (/ stacks-block-height (var-get digest-frequency)))
      (stale-info (count-stale-packages project-id))
    )
    (asserts! (is-eq tx-sender (get owner project-data)) err-unauthorized)
    
    (map-set weekly-digest
      { week-number: current-week, project-id: project-id }
      {
        stale-count: (get stale stale-info),
        critical-count: (get critical stale-info),
        generated-at: stacks-block-height
      }
    )
    
    (var-set last-digest-block stacks-block-height)
    (var-set alert-counter (+ (var-get alert-counter) u1))
    (ok stale-info)
  )
)

;; read only functions

(define-read-only (get-dependency-info (project-id (string-ascii 64)) (package-name (string-ascii 64)))
  (ok (map-get? dependencies { project-id: project-id, package-name: package-name }))
)

(define-read-only (get-project-info (project-id (string-ascii 64)))
  (ok (map-get? project-registry { project-id: project-id }))
)

(define-read-only (get-staleness-score (project-id (string-ascii 64)) (package-name (string-ascii 64)))
  (ok (get staleness-score (default-to
    { current-version: "", latest-version: "", last-updated: u0, staleness-score: u0, maintainer: tx-sender, is-critical: false }
    (map-get? dependencies { project-id: project-id, package-name: package-name })
  )))
)

(define-read-only (get-staleness-level (project-id (string-ascii 64)) (package-name (string-ascii 64)))
  (let
    (
      (dep-data (unwrap! (map-get? dependencies { project-id: project-id, package-name: package-name }) err-not-found))
      (age (- stacks-block-height (get last-updated dep-data)))
    )
    (ok
      (if (<= age fresh-threshold)
        "fresh"
        (if (<= age warning-threshold)
          "warning"
          (if (<= age stale-threshold)
            "stale"
            "critical"
          )
        )
      )
    )
  )
)

(define-read-only (get-subscription-status (subscriber principal) (project-id (string-ascii 64)))
  (ok (map-get? alert-subscriptions { subscriber: subscriber, project-id: project-id }))
)

(define-read-only (get-weekly-digest (week-number uint) (project-id (string-ascii 64)))
  (ok (map-get? weekly-digest { week-number: week-number, project-id: project-id }))
)

(define-read-only (get-total-dependencies)
  (ok (var-get total-dependencies))
)

(define-read-only (get-total-projects)
  (ok (var-get total-projects))
)

(define-read-only (get-alert-count)
  (ok (var-get alert-counter))
)

;; private functions

(define-private (calculate-staleness-internal (current (string-ascii 32)) (latest (string-ascii 32)))
  (if (is-eq current latest)
    u0
    (let
      (
        (version-diff (calculate-version-difference current latest))
      )
      (if (>= version-diff u10)
        u100
        (* version-diff u10)
      )
    )
  )
)

(define-private (calculate-version-difference (current (string-ascii 32)) (latest (string-ascii 32)))
  (if (is-eq current latest)
    u0
    u5
  )
)

(define-private (count-stale-packages (project-id (string-ascii 64)))
  { stale: u0, critical: u0 }
)

