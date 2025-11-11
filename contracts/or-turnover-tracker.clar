;; OR Turnover Tracker Smart Contract
;; Tracks operating room cleaning times, analyzes delays, and optimizes workflows

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-not-found (err u101))
(define-constant err-already-completed (err u102))
(define-constant err-invalid-input (err u103))
(define-constant err-unauthorized (err u104))
(define-constant err-session-active (err u105))

;; Data Variables
(define-data-var session-counter uint u0)
(define-data-var delay-counter uint u0)
(define-data-var facility-target-time uint u20) ;; Target turnover time in minutes

;; Data Maps

;; Turnover Sessions - tracks complete OR turnover cycles
(define-map turnover-sessions
  { session-id: uint }
  {
    room-id: (string-ascii 20),
    start-time: uint,
    end-time: (optional uint),
    staff-id: (string-ascii 50),
    case-type: (string-ascii 50),
    service-line: (string-ascii 50),
    total-delay-minutes: uint,
    is-completed: bool,
    recorded-by: principal
  }
)

;; Delay Events - captures individual delay occurrences
(define-map delay-events
  { delay-id: uint }
  {
    session-id: uint,
    delay-category: (string-ascii 50),
    delay-minutes: uint,
    delay-description: (string-utf8 256),
    timestamp: uint,
    reported-by: principal
  }
)

;; Room Performance Stats - aggregated metrics per room
(define-map room-statistics
  { room-id: (string-ascii 20) }
  {
    total-sessions: uint,
    total-turnover-minutes: uint,
    total-delays: uint,
    total-delay-minutes: uint,
    last-updated: uint
  }
)

;; Authorized Staff - controls who can record data
(define-map authorized-staff
  { staff-principal: principal }
  { is-authorized: bool, role: (string-ascii 30) }
)

;; Active Sessions by Room - tracks ongoing turnovers
(define-map active-room-sessions
  { room-id: (string-ascii 20) }
  { session-id: uint }
)

;; Private Functions

(define-private (is-authorized (user principal))
  (or 
    (is-eq user contract-owner)
    (default-to false (get is-authorized (map-get? authorized-staff { staff-principal: user })))
  )
)

(define-private (update-room-stats (room-id (string-ascii 20)) (turnover-minutes uint) (delay-minutes uint))
  (let (
    (current-stats (default-to 
      { total-sessions: u0, total-turnover-minutes: u0, total-delays: u0, total-delay-minutes: u0, last-updated: u0 }
      (map-get? room-statistics { room-id: room-id })
    ))
  )
    (map-set room-statistics
      { room-id: room-id }
      {
        total-sessions: (+ (get total-sessions current-stats) u1),
        total-turnover-minutes: (+ (get total-turnover-minutes current-stats) turnover-minutes),
        total-delays: (if (> delay-minutes u0) (+ (get total-delays current-stats) u1) (get total-delays current-stats)),
        total-delay-minutes: (+ (get total-delay-minutes current-stats) delay-minutes),
        last-updated: block-height
      }
    )
  )
)

;; Public Functions

;; Start a new turnover session
(define-public (start-turnover-session 
  (room-id (string-ascii 20))
  (staff-id (string-ascii 50))
  (case-type (string-ascii 50))
  (service-line (string-ascii 50))
)
  (let (
    (new-session-id (+ (var-get session-counter) u1))
  )
    (asserts! (is-authorized tx-sender) err-unauthorized)
    (asserts! (is-none (map-get? active-room-sessions { room-id: room-id })) err-session-active)
    (asserts! (> (len room-id) u0) err-invalid-input)
    
    (map-set turnover-sessions
      { session-id: new-session-id }
      {
        room-id: room-id,
        start-time: block-height,
        end-time: none,
        staff-id: staff-id,
        case-type: case-type,
        service-line: service-line,
        total-delay-minutes: u0,
        is-completed: false,
        recorded-by: tx-sender
      }
    )
    
    (map-set active-room-sessions { room-id: room-id } { session-id: new-session-id })
    (var-set session-counter new-session-id)
    (ok new-session-id)
  )
)

;; Complete a turnover session
(define-public (complete-turnover-session (session-id uint))
  (let (
    (session (unwrap! (map-get? turnover-sessions { session-id: session-id }) err-not-found))
    (turnover-duration (- block-height (get start-time session)))
  )
    (asserts! (is-authorized tx-sender) err-unauthorized)
    (asserts! (not (get is-completed session)) err-already-completed)
    
    (map-set turnover-sessions
      { session-id: session-id }
      (merge session {
        end-time: (some block-height),
        is-completed: true
      })
    )
    
    (map-delete active-room-sessions { room-id: (get room-id session) })
    (update-room-stats (get room-id session) turnover-duration (get total-delay-minutes session))
    (ok turnover-duration)
  )
)

;; Record a delay event
(define-public (record-delay
  (session-id uint)
  (delay-category (string-ascii 50))
  (delay-minutes uint)
  (delay-description (string-utf8 256))
)
  (let (
    (session (unwrap! (map-get? turnover-sessions { session-id: session-id }) err-not-found))
    (new-delay-id (+ (var-get delay-counter) u1))
  )
    (asserts! (is-authorized tx-sender) err-unauthorized)
    (asserts! (not (get is-completed session)) err-already-completed)
    (asserts! (> delay-minutes u0) err-invalid-input)
    
    (map-set delay-events
      { delay-id: new-delay-id }
      {
        session-id: session-id,
        delay-category: delay-category,
        delay-minutes: delay-minutes,
        delay-description: delay-description,
        timestamp: block-height,
        reported-by: tx-sender
      }
    )
    
    (map-set turnover-sessions
      { session-id: session-id }
      (merge session {
        total-delay-minutes: (+ (get total-delay-minutes session) delay-minutes)
      })
    )
    
    (var-set delay-counter new-delay-id)
    (ok new-delay-id)
  )
)

;; Authorize staff member
(define-public (authorize-staff (staff-principal principal) (role (string-ascii 30)))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (ok (map-set authorized-staff 
      { staff-principal: staff-principal }
      { is-authorized: true, role: role }
    ))
  )
)

;; Revoke staff authorization
(define-public (revoke-staff-authorization (staff-principal principal))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (ok (map-delete authorized-staff { staff-principal: staff-principal }))
  )
)

;; Update facility target time
(define-public (set-target-time (new-target uint))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (asserts! (> new-target u0) err-invalid-input)
    (ok (var-set facility-target-time new-target))
  )
)

;; Read-Only Functions

;; Get turnover session details
(define-read-only (get-turnover-session (session-id uint))
  (map-get? turnover-sessions { session-id: session-id })
)

;; Get delay event details
(define-read-only (get-delay-event (delay-id uint))
  (map-get? delay-events { delay-id: delay-id })
)

;; Get room performance statistics
(define-read-only (get-room-performance (room-id (string-ascii 20)))
  (map-get? room-statistics { room-id: room-id })
)

;; Calculate average turnover time for a room
(define-read-only (get-average-turnover-time (room-id (string-ascii 20)))
  (let (
    (stats (map-get? room-statistics { room-id: room-id }))
  )
    (match stats
      room-data
        (if (> (get total-sessions room-data) u0)
          (ok (/ (get total-turnover-minutes room-data) (get total-sessions room-data)))
          (ok u0)
        )
      (ok u0)
    )
  )
)

;; Check if room meets target efficiency
(define-read-only (is-room-efficient (room-id (string-ascii 20)))
  (let (
    (avg-time (unwrap! (get-average-turnover-time room-id) (ok false)))
    (target (var-get facility-target-time))
  )
    (ok (<= avg-time target))
  )
)

;; Get active session for a room
(define-read-only (get-active-session (room-id (string-ascii 20)))
  (map-get? active-room-sessions { room-id: room-id })
)

;; Check if staff is authorized
(define-read-only (check-authorization (staff-principal principal))
  (ok (is-authorized staff-principal))
)

;; Get facility target time
(define-read-only (get-facility-target)
  (ok (var-get facility-target-time))
)

;; Get total sessions count
(define-read-only (get-total-sessions)
  (ok (var-get session-counter))
)

;; Get total delays count
(define-read-only (get-total-delays)
  (ok (var-get delay-counter))
)

;; Calculate delay percentage for a room
(define-read-only (get-room-delay-percentage (room-id (string-ascii 20)))
  (let (
    (stats (map-get? room-statistics { room-id: room-id }))
  )
    (match stats
      room-data
        (if (> (get total-turnover-minutes room-data) u0)
          (ok (/ (* (get total-delay-minutes room-data) u100) (get total-turnover-minutes room-data)))
          (ok u0)
        )
      (ok u0)
    )
  )
)


;; title: or-turnover-tracker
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

