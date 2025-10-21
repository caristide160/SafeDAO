;; SafeDAO - Blockchain Neighborhood Watch Smart Contract
;; A decentralized neighborhood watch system for verified safety reporting

;; Constants
(define-constant CONTRACT-OWNER tx-sender)
(define-constant ERR-UNAUTHORIZED (err u100))
(define-constant ERR-NOT-FOUND (err u101))
(define-constant ERR-INVALID-INPUT (err u102))
(define-constant ERR-ALREADY-VERIFIED (err u103))
(define-constant ERR-INSUFFICIENT-REPUTATION (err u104))
(define-constant ERR-ALREADY-RESOLVED (err u105))
(define-constant ERR-INSUFFICIENT-VERIFICATIONS (err u106))

;; Minimum reputation required to verify reports
(define-constant MIN-REPUTATION-TO-VERIFY u50)
;; Minimum verifications needed to mark report as verified
(define-constant MIN-VERIFICATIONS-REQUIRED u3)
;; Maximum severity level (1-5 scale)
(define-constant MAX-SEVERITY-LEVEL u5)
;; Reputation reward for submitting verified report
(define-constant REPORT-REPUTATION-REWARD u10)
;; Reputation reward for verifying report
(define-constant VERIFICATION-REPUTATION-REWARD u5)
;; Maximum description length
(define-constant MAX-DESCRIPTION-LENGTH u500)

;; Data Variables
(define-data-var next-report-id uint u1)
(define-data-var total-reports uint u0)
(define-data-var total-verified-reports uint u0)
(define-data-var total-resolved-incidents uint u0)

;; Data Maps

;; Safety Reports Storage
(define-map safety-reports 
    uint
    {
        reporter: principal,
        location: (string-ascii 100),
        severity: uint,
        description: (string-utf8 500),
        timestamp: uint,
        verified: bool,
        resolved: bool,
        verification-count: uint,
        report-type: (string-ascii 50)
    }
)

;; User Reputation System
(define-map user-reputation
    principal
    {
        total-reputation: uint,
        reports-submitted: uint,
        reports-verified: uint,
        verifications-performed: uint,
        last-activity: uint
    }
)

;; Report Verifications Tracking
(define-map report-verifications
    {report-id: uint, verifier: principal}
    {
        verified-at: uint,
        verification-valid: bool
    }
)

;; Area-based Report Tracking
(define-map area-reports
    (string-ascii 100)
    (list 100 uint)
)

;; Incident Resolution Details
(define-map incident-resolutions
    uint
    {
        resolver: principal,
        resolution-timestamp: uint,
        resolution-notes: (string-utf8 200),
        resolution-type: (string-ascii 30)
    }
)

;; User Activity Tracking
(define-map user-activities
    principal
    (list 50 uint)
)

;; Helper Functions

;; Check if user exists in reputation system
(define-private (user-exists (user principal))
    (is-some (map-get? user-reputation user))
)

;; Initialize user reputation if not exists
(define-private (ensure-user-exists (user principal))
    (if (user-exists user)
        true
        (begin
            (map-set user-reputation user {
                total-reputation: u100,
                reports-submitted: u0,
                reports-verified: u0,
                verifications-performed: u0,
                last-activity: stacks-block-height
            })
            true
        )
    )
)

;; Validate severity level
(define-private (valid-severity (severity uint))
    (and (> severity u0) (<= severity MAX-SEVERITY-LEVEL))
)

;; Validate description length
(define-private (valid-description-length (description (string-utf8 500)))
    (<= (len description) MAX-DESCRIPTION-LENGTH)
)

;; Check if user has minimum reputation to verify
(define-private (can-verify-reports (user principal))
    (match (map-get? user-reputation user)
        user-data (>= (get total-reputation user-data) MIN-REPUTATION-TO-VERIFY)
        false
    )
)

;; Update user's last activity
(define-private (update-user-activity (user principal))
    (match (map-get? user-reputation user)
        user-data 
        (map-set user-reputation user
            (merge user-data { last-activity: stacks-block-height })
        )
        false
    )
)

;; Add report to area tracking
(define-private (add-report-to-area (location (string-ascii 100)) (report-id uint))
    (let (
        (current-reports (default-to (list) (map-get? area-reports location)))
        (updated-reports (unwrap! (as-max-len? (append current-reports report-id) u100) false))
    )
        (map-set area-reports location updated-reports)
        true
    )
)

;; Public Functions

;; Submit a new safety report
(define-public (submit-report (location (string-ascii 100)) 
                            (severity uint) 
                            (description (string-utf8 500))
                            (report-type (string-ascii 50)))
    (let (
        (report-id (var-get next-report-id))
        (reporter tx-sender)
    )
        ;; Validate inputs
        (asserts! (> (len location) u0) ERR-INVALID-INPUT)
        (asserts! (valid-severity severity) ERR-INVALID-INPUT)
        (asserts! (> (len description) u0) ERR-INVALID-INPUT)
        (asserts! (valid-description-length description) ERR-INVALID-INPUT)
        (asserts! (> (len report-type) u0) ERR-INVALID-INPUT)
        
        ;; Ensure user exists in system
        (asserts! (ensure-user-exists reporter) ERR-INVALID-INPUT)
        
        ;; Create the safety report
        (map-set safety-reports report-id {
            reporter: reporter,
            location: location,
            severity: severity,
            description: description,
            timestamp: stacks-block-height,
            verified: false,
            resolved: false,
            verification-count: u0,
            report-type: report-type
        })
        
        ;; Update counters
        (var-set next-report-id (+ report-id u1))
        (var-set total-reports (+ (var-get total-reports) u1))
        
        ;; Update user statistics
        (match (map-get? user-reputation reporter)
            user-data
            (map-set user-reputation reporter
                (merge user-data {
                    reports-submitted: (+ (get reports-submitted user-data) u1),
                    last-activity: stacks-block-height
                })
            )
            false
        )
        
        ;; Add report to area tracking
        (add-report-to-area location report-id)
        
        (ok report-id)
    )
)

;; Verify an existing safety report
(define-public (verify-report (report-id uint))
    (let (
        (verifier tx-sender)
        (verification-key {report-id: report-id, verifier: verifier})
    )
        ;; Check if report exists
        (match (map-get? safety-reports report-id)
            report-data
            (begin
                ;; Ensure user exists and can verify
                (asserts! (ensure-user-exists verifier) ERR-UNAUTHORIZED)
                (asserts! (can-verify-reports verifier) ERR-INSUFFICIENT-REPUTATION)
                
                ;; Check if already verified by this user
                (asserts! (is-none (map-get? report-verifications verification-key)) ERR-ALREADY-VERIFIED)
                
                ;; Check if report is not already resolved
                (asserts! (not (get resolved report-data)) ERR-ALREADY-RESOLVED)
                
                ;; Cannot verify own report
                (asserts! (not (is-eq verifier (get reporter report-data))) ERR-UNAUTHORIZED)
                
                ;; Record the verification
                (map-set report-verifications verification-key {
                    verified-at: stacks-block-height,
                    verification-valid: true
                })
                
                ;; Update verification count
                (let (
                    (new-verification-count (+ (get verification-count report-data) u1))
                    (is-now-verified (>= new-verification-count MIN-VERIFICATIONS-REQUIRED))
                )
                    ;; Update report with new verification count
                    (map-set safety-reports report-id
                        (merge report-data {
                            verification-count: new-verification-count,
                            verified: is-now-verified
                        })
                    )
                    
                    ;; If report is now verified for the first time
                    (if (and is-now-verified (not (get verified report-data)))
                        (begin
                            ;; Update verified reports counter
                            (var-set total-verified-reports (+ (var-get total-verified-reports) u1))
                            
                            ;; Reward the original reporter
                            (match (map-get? user-reputation (get reporter report-data))
                                reporter-data
                                (map-set user-reputation (get reporter report-data)
                                    (merge reporter-data {
                                        total-reputation: (+ (get total-reputation reporter-data) REPORT-REPUTATION-REWARD),
                                        reports-verified: (+ (get reports-verified reporter-data) u1)
                                    })
                                )
                                false
                            )
                        )
                        true
                    )
                    
                    ;; Reward the verifier
                    (match (map-get? user-reputation verifier)
                        verifier-data
                        (map-set user-reputation verifier
                            (merge verifier-data {
                                total-reputation: (+ (get total-reputation verifier-data) VERIFICATION-REPUTATION-REWARD),
                                verifications-performed: (+ (get verifications-performed verifier-data) u1),
                                last-activity: stacks-block-height
                            })
                        )
                        false
                    )
                    
                    (ok new-verification-count)
                )
            )
            ERR-NOT-FOUND
        )
    )
)

;; Resolve an incident
(define-public (resolve-incident (report-id uint) 
                                (resolution-notes (string-utf8 200))
                                (resolution-type (string-ascii 30)))
    (let (
        (resolver tx-sender)
    )
        ;; Check if report exists
        (match (map-get? safety-reports report-id)
            report-data
            (begin
                ;; Ensure user exists and has sufficient reputation
                (asserts! (ensure-user-exists resolver) ERR-UNAUTHORIZED)
                (asserts! (can-verify-reports resolver) ERR-INSUFFICIENT-REPUTATION)
                
                ;; Check if report is verified
                (asserts! (get verified report-data) ERR-INSUFFICIENT-VERIFICATIONS)
                
                ;; Check if not already resolved
                (asserts! (not (get resolved report-data)) ERR-ALREADY-RESOLVED)
                
                ;; Validate inputs
                (asserts! (> (len resolution-notes) u0) ERR-INVALID-INPUT)
                (asserts! (> (len resolution-type) u0) ERR-INVALID-INPUT)
                
                ;; Mark report as resolved
                (map-set safety-reports report-id
                    (merge report-data { resolved: true })
                )
                
                ;; Record resolution details
                (map-set incident-resolutions report-id {
                    resolver: resolver,
                    resolution-timestamp: stacks-block-height,
                    resolution-notes: resolution-notes,
                    resolution-type: resolution-type
                })
                
                ;; Update resolved incidents counter
                (var-set total-resolved-incidents (+ (var-get total-resolved-incidents) u1))
                
                ;; Update resolver activity
                (update-user-activity resolver)
                
                (ok true)
            )
            ERR-NOT-FOUND
        )
    )
)

;; Update user reputation (admin function for manual adjustments)
(define-public (update-user-reputation (user principal) (reputation-change int))
    (begin
        ;; Only contract owner can manually update reputation
        (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-UNAUTHORIZED)
        (asserts! (ensure-user-exists user) ERR-NOT-FOUND)
        
        (match (map-get? user-reputation user)
            user-data
            (let (
                (current-rep (get total-reputation user-data))
                (new-rep (if (< reputation-change 0)
                    (if (> (to-uint (- 0 reputation-change)) current-rep) u0 (- current-rep (to-uint (- 0 reputation-change))))
                    (+ current-rep (to-uint reputation-change))
                ))
            )
                (map-set user-reputation user
                    (merge user-data {
                        total-reputation: new-rep,
                        last-activity: stacks-block-height
                    })
                )
                (ok new-rep)
            )
            ERR-NOT-FOUND
        )
    )
)

;; Read-Only Functions

;; Get safety report details
(define-read-only (get-report (report-id uint))
    (map-get? safety-reports report-id)
)

;; Get user reputation information
(define-read-only (get-user-reputation (user principal))
    (map-get? user-reputation user)
)

;; Get reports in a specific area
(define-read-only (get-area-reports (location (string-ascii 100)))
    (map-get? area-reports location)
)

;; Get verification count for a report
(define-read-only (get-verification-count (report-id uint))
    (match (map-get? safety-reports report-id)
        report-data (some (get verification-count report-data))
        none
    )
)

;; Check if user has verified a specific report
(define-read-only (has-user-verified-report (user principal) (report-id uint))
    (is-some (map-get? report-verifications {report-id: report-id, verifier: user}))
)

;; Get incident resolution details
(define-read-only (get-resolution-details (report-id uint))
    (map-get? incident-resolutions report-id)
)

;; Get contract statistics
(define-read-only (get-contract-stats)
    {
        total-reports: (var-get total-reports),
        total-verified-reports: (var-get total-verified-reports),
        total-resolved-incidents: (var-get total-resolved-incidents),
        next-report-id: (var-get next-report-id)
    }
)

;; Get user activity summary
(define-read-only (get-user-activity-summary (user principal))
    (match (map-get? user-reputation user)
        user-data 
        (some {
            reputation: (get total-reputation user-data),
            reports-submitted: (get reports-submitted user-data),
            reports-verified: (get reports-verified user-data),
            verifications-performed: (get verifications-performed user-data),
            last-activity: (get last-activity user-data),
            can-verify: (>= (get total-reputation user-data) MIN-REPUTATION-TO-VERIFY)
        })
        none
    )
)

;; Check if report is fully verified
(define-read-only (is-report-verified (report-id uint))
    (match (map-get? safety-reports report-id)
        report-data (get verified report-data)
        false
    )
)

;; Check if incident is resolved
(define-read-only (is-incident-resolved (report-id uint))
    (match (map-get? safety-reports report-id)
        report-data (get resolved report-data)
        false
    )
)

;; Get reports by severity level
(define-read-only (get-reports-by-severity (severity uint))
    ;; This would require iteration in a production system
    ;; For now, returns validation of severity level
    (ok (valid-severity severity))
)

;; Get recent activity (last 10 reports)
(define-read-only (get-recent-reports)
    (let (
        (current-id (var-get next-report-id))
        (start-id (if (> current-id u10) (- current-id u10) u1))
    )
        ;; Return range for recent reports
        {start-id: start-id, end-id: (- current-id u1)}
    )
)

;; title: safe-dao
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

