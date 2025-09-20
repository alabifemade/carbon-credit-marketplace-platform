;; Carbon Verification Contract
;; Verify and certify carbon reduction activities and offset projects

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-not-found (err u101))
(define-constant err-unauthorized (err u102))
(define-constant err-invalid-input (err u103))
(define-constant err-already-exists (err u104))
(define-constant err-invalid-status (err u105))

;; Project status constants
(define-constant status-pending "pending")
(define-constant status-under-review "under-review")
(define-constant status-verified "verified")
(define-constant status-rejected "rejected")
(define-constant status-expired "expired")

;; Methodology types
(define-constant method-reforestation "reforestation")
(define-constant method-renewable-energy "renewable-energy")
(define-constant method-energy-efficiency "energy-efficiency")
(define-constant method-methane-capture "methane-capture")
(define-constant method-soil-carbon "soil-carbon")

;; Data Variables
(define-data-var next-project-id uint u1)
(define-data-var next-verifier-id uint u1)
(define-data-var verification-fee uint u1000000) ;; 1 STX in microSTX
(define-data-var min-verification-period uint u2160) ;; ~15 days

;; Data Maps
(define-map carbon-projects uint {
    developer: principal,
    title: (string-ascii 100),
    description: (string-ascii 500),
    methodology: (string-ascii 50),
    location: (string-ascii 100),
    estimated-credits: uint,
    verification-standard: (string-ascii 50),
    status: (string-ascii 20),
    created-at: uint,
    verified-at: (optional uint),
    expires-at: (optional uint),
    assigned-verifier: (optional principal)
})

(define-map project-evidence uint {
    documentation-hash: (string-ascii 64),
    methodology-document: (string-ascii 64),
    baseline-study: (string-ascii 64),
    monitoring-report: (string-ascii 64),
    additional-evidence: (string-ascii 200)
})

(define-map verified-credits uint {
    project-id: uint,
    credits-issued: uint,
    vintage-year: uint,
    serial-number: (string-ascii 50),
    co2-equivalent: uint,
    verification-date: uint,
    expiry-date: uint,
    retired: bool
})

(define-map verifiers principal {
    verifier-id: uint,
    name: (string-ascii 100),
    accreditation: (string-ascii 100),
    specializations: (list 5 (string-ascii 50)),
    active: bool,
    verification-count: uint,
    reputation-score: uint,
    created-at: uint
})

(define-map verification-reports uint {
    project-id: uint,
    verifier: principal,
    methodology-compliance: bool,
    additionality-assessment: bool,
    permanence-risk: uint,
    leakage-risk: uint,
    credits-recommended: uint,
    report-hash: (string-ascii 64),
    submitted-at: uint,
    approved: bool
})

(define-map developer-projects principal (list 20 uint))
(define-map verifier-assignments principal (list 10 uint))
(define-map methodology-standards (string-ascii 50) {
    min-project-duration: uint,
    max-credits-per-hectare: uint,
    required-monitoring-frequency: uint,
    additionality-required: bool
})

;; Read-only functions
(define-read-only (get-project (project-id uint))
    (map-get? carbon-projects project-id)
)

(define-read-only (get-project-evidence (project-id uint))
    (map-get? project-evidence project-id)
)

(define-read-only (get-verified-credits (credit-id uint))
    (map-get? verified-credits credit-id)
)

(define-read-only (get-verifier (verifier principal))
    (map-get? verifiers verifier)
)

(define-read-only (get-verification-report (project-id uint))
    (map-get? verification-reports project-id)
)

(define-read-only (get-developer-projects (developer principal))
    (default-to (list) (map-get? developer-projects developer))
)

(define-read-only (get-verifier-assignments (verifier principal))
    (default-to (list) (map-get? verifier-assignments verifier))
)

(define-read-only (get-methodology-standards (methodology (string-ascii 50)))
    (map-get? methodology-standards methodology)
)

(define-read-only (get-verification-fee)
    (var-get verification-fee)
)

(define-read-only (get-project-status (project-id uint))
    (match (get-project project-id)
        project (some (get status project))
        none
    )
)

(define-read-only (calculate-carbon-credits (co2-reduced uint) (monitoring-period uint))
    (/ (* co2-reduced monitoring-period) u1000)
)

(define-read-only (is-project-expired (project-id uint))
    (match (get-project project-id)
        project (match (get expires-at project)
            expiry (> block-height expiry)
            false
        )
        true
    )
)

;; Public functions
(define-public (register-project (title (string-ascii 100)) (description (string-ascii 500)) (methodology (string-ascii 50)) (location (string-ascii 100)) (estimated-credits uint) (verification-standard (string-ascii 50)))
    (let (
        (project-id (var-get next-project-id))
        (developer tx-sender)
        (current-projects (get-developer-projects developer))
    )
        (asserts! (> (len title) u0) err-invalid-input)
        (asserts! (> estimated-credits u0) err-invalid-input)
        
        (map-set carbon-projects project-id {
            developer: developer,
            title: title,
            description: description,
            methodology: methodology,
            location: location,
            estimated-credits: estimated-credits,
            verification-standard: verification-standard,
            status: status-pending,
            created-at: block-height,
            verified-at: none,
            expires-at: none,
            assigned-verifier: none
        })
        
        (map-set developer-projects developer (unwrap! (as-max-len? (append current-projects project-id) u20) err-invalid-input))
        
        (var-set next-project-id (+ project-id u1))
        (ok project-id)
    )
)

(define-public (submit-evidence (project-id uint) (documentation-hash (string-ascii 64)) (methodology-document (string-ascii 64)) (baseline-study (string-ascii 64)) (monitoring-report (string-ascii 64)) (additional-evidence (string-ascii 200)))
    (let (
        (project (unwrap! (get-project project-id) err-not-found))
    )
        (asserts! (is-eq tx-sender (get developer project)) err-unauthorized)
        (asserts! (is-eq (get status project) status-pending) err-invalid-status)
        
        (map-set project-evidence project-id {
            documentation-hash: documentation-hash,
            methodology-document: methodology-document,
            baseline-study: baseline-study,
            monitoring-report: monitoring-report,
            additional-evidence: additional-evidence
        })
        
        (map-set carbon-projects project-id (merge project { status: status-under-review }))
        (ok true)
    )
)

(define-public (register-verifier (name (string-ascii 100)) (accreditation (string-ascii 100)) (specializations (list 5 (string-ascii 50))))
    (let (
        (verifier tx-sender)
        (verifier-id (var-get next-verifier-id))
    )
        (asserts! (is-none (get-verifier verifier)) err-already-exists)
        (asserts! (> (len name) u0) err-invalid-input)
        
        (map-set verifiers verifier {
            verifier-id: verifier-id,
            name: name,
            accreditation: accreditation,
            specializations: specializations,
            active: false,
            verification-count: u0,
            reputation-score: u50,
            created-at: block-height
        })
        
        (var-set next-verifier-id (+ verifier-id u1))
        (ok verifier-id)
    )
)

(define-public (approve-verifier (verifier principal))
    (let (
        (verifier-data (unwrap! (get-verifier verifier) err-not-found))
    )
        (asserts! (is-eq tx-sender contract-owner) err-owner-only)
        (map-set verifiers verifier (merge verifier-data { active: true }))
        (ok verifier)
    )
)

(define-public (assign-verifier (project-id uint) (verifier principal))
    (let (
        (project (unwrap! (get-project project-id) err-not-found))
        (verifier-data (unwrap! (get-verifier verifier) err-not-found))
        (current-assignments (get-verifier-assignments verifier))
    )
        (asserts! (is-eq tx-sender contract-owner) err-owner-only)
        (asserts! (is-eq (get status project) status-under-review) err-invalid-status)
        (asserts! (get active verifier-data) err-unauthorized)
        
        (map-set carbon-projects project-id (merge project { assigned-verifier: (some verifier) }))
        (map-set verifier-assignments verifier (unwrap! (as-max-len? (append current-assignments project-id) u10) err-invalid-input))
        (ok true)
    )
)

(define-public (submit-verification-report (project-id uint) (methodology-compliance bool) (additionality-assessment bool) (permanence-risk uint) (leakage-risk uint) (credits-recommended uint) (report-hash (string-ascii 64)))
    (let (
        (project (unwrap! (get-project project-id) err-not-found))
        (verifier tx-sender)
    )
        (asserts! (is-some (get assigned-verifier project)) err-unauthorized)
        (asserts! (is-eq (some verifier) (get assigned-verifier project)) err-unauthorized)
        (asserts! (and (<= permanence-risk u5) (>= permanence-risk u1)) err-invalid-input)
        (asserts! (and (<= leakage-risk u5) (>= leakage-risk u1)) err-invalid-input)
        
        (map-set verification-reports project-id {
            project-id: project-id,
            verifier: verifier,
            methodology-compliance: methodology-compliance,
            additionality-assessment: additionality-assessment,
            permanence-risk: permanence-risk,
            leakage-risk: leakage-risk,
            credits-recommended: credits-recommended,
            report-hash: report-hash,
            submitted-at: block-height,
            approved: false
        })
        
        (ok true)
    )
)

(define-public (approve-verification (project-id uint) (credits-to-issue uint))
    (let (
        (project (unwrap! (get-project project-id) err-not-found))
        (report (unwrap! (get-verification-report project-id) err-not-found))
        (verifier-data (unwrap! (get-verifier (get verifier report)) err-not-found))
    )
        (asserts! (is-eq tx-sender contract-owner) err-owner-only)
        (asserts! (<= credits-to-issue (get credits-recommended report)) err-invalid-input)
        
        ;; Update project status to verified
        (map-set carbon-projects project-id (merge project {
            status: status-verified,
            verified-at: (some block-height),
            expires-at: (some (+ block-height u52560))
        }))
        
        ;; Mark verification report as approved
        (map-set verification-reports project-id (merge report { approved: true }))
        
        ;; Issue verified credits
        (map-set verified-credits project-id {
            project-id: project-id,
            credits-issued: credits-to-issue,
            vintage-year: (/ block-height u52560),
            serial-number: "CC-001",
            co2-equivalent: (* credits-to-issue u1000),
            verification-date: block-height,
            expiry-date: (+ block-height u262800),
            retired: false
        })
        
        ;; Update verifier reputation
        (map-set verifiers (get verifier report) (merge verifier-data {
            verification-count: (+ (get verification-count verifier-data) u1),
            reputation-score: (if (> (+ (get reputation-score verifier-data) u5) u100) u100 (+ (get reputation-score verifier-data) u5))
        }))
        
        (ok credits-to-issue)
    )
)

(define-public (retire-credits (credit-id uint) (retirement-reason (string-ascii 200)))
    (let (
        (credits (unwrap! (get-verified-credits credit-id) err-not-found))
        (project (unwrap! (get-project (get project-id credits)) err-not-found))
    )
        (asserts! (is-eq tx-sender (get developer project)) err-unauthorized)
        (asserts! (not (get retired credits)) err-invalid-status)
        
        (map-set verified-credits credit-id (merge credits { retired: true }))
        (ok true)
    )
)

(define-public (set-methodology-standards (methodology (string-ascii 50)) (min-duration uint) (max-credits-per-hectare uint) (monitoring-frequency uint) (additionality-required bool))
    (begin
        (asserts! (is-eq tx-sender contract-owner) err-owner-only)
        (map-set methodology-standards methodology {
            min-project-duration: min-duration,
            max-credits-per-hectare: max-credits-per-hectare,
            required-monitoring-frequency: monitoring-frequency,
            additionality-required: additionality-required
        })
        (ok methodology)
    )
)

(define-public (update-verification-fee (new-fee uint))
    (begin
        (asserts! (is-eq tx-sender contract-owner) err-owner-only)
        (var-set verification-fee new-fee)
        (ok new-fee)
    )
)

(define-public (reject-project (project-id uint) (rejection-reason (string-ascii 200)))
    (let (
        (project (unwrap! (get-project project-id) err-not-found))
    )
        (asserts! (is-eq tx-sender contract-owner) err-owner-only)
        (asserts! (is-eq (get status project) status-under-review) err-invalid-status)
        
        (map-set carbon-projects project-id (merge project { status: status-rejected }))
        (ok true)
    )
)


;; title: carbon-verification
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

