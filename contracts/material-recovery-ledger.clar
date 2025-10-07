;; Material Recovery Ledger Contract
;; Tracks devices, components, and recovered materials through processing stages

;; Define constants
(define-constant ERR_NOT_AUTHORIZED (err u401))
(define-constant ERR_INVALID_INPUT (err u400))
(define-constant ERR_ALREADY_EXISTS (err u409))
(define-constant ERR_NOT_FOUND (err u404))
(define-constant ERR_INVALID_STAGE (err u422))
(define-constant ERR_INVALID_STATUS (err u423))

;; Define contract owner
(define-constant CONTRACT_OWNER tx-sender)

;; Define processing stages
(define-constant STAGE_RECEIVED u1)
(define-constant STAGE_SORTING u2)
(define-constant STAGE_DISMANTLING u3)
(define-constant STAGE_PROCESSING u4)
(define-constant STAGE_RECOVERY u5)
(define-constant STAGE_COMPLETE u6)

;; Define material status
(define-constant STATUS_ACTIVE u1)
(define-constant STATUS_PROCESSED u2)
(define-constant STATUS_DISPOSED u3)
(define-constant STATUS_RECOVERED u4)

;; Define data structures
(define-map material-registry
    { material-id: (string-ascii 50) }
    {
        device-type: (string-ascii 100),
        brand-model: (string-ascii 200),
        weight: uint,
        source: principal,
        processor: (optional principal),
        current-stage: uint,
        status: uint,
        registration-block: uint,
        last-updated: uint
    }
)

(define-map stage-history
    { material-id: (string-ascii 50), stage: uint }
    {
        processor: principal,
        timestamp: uint,
        notes: (string-ascii 500),
        verified: bool
    }
)

(define-map recovery-records
    { material-id: (string-ascii 50) }
    {
        recovered-materials: (list 20 (string-ascii 50)),
        recovery-weight: uint,
        recovery-rate: uint,
        disposal-weight: uint,
        recovery-processor: principal,
        completion-block: uint
    }
)

(define-map processor-performance
    { processor: principal }
    {
        total-materials-processed: uint,
        total-weight-processed: uint,
        average-recovery-rate: uint,
        materials-in-progress: uint,
        last-activity: uint
    }
)

;; Define data variables
(define-data-var total-materials uint u0)
(define-data-var total-weight-processed uint u0)
(define-data-var authorized-processors (list 100 principal) (list))

;; Read-only functions
(define-read-only (get-material-info (material-id (string-ascii 50)))
    (map-get? material-registry { material-id: material-id })
)

(define-read-only (get-stage-history (material-id (string-ascii 50)) (stage uint))
    (map-get? stage-history { material-id: material-id, stage: stage })
)

(define-read-only (get-recovery-record (material-id (string-ascii 50)))
    (map-get? recovery-records { material-id: material-id })
)

(define-read-only (get-processor-performance (processor principal))
    (map-get? processor-performance { processor: processor })
)

(define-read-only (is-authorized-processor (processor principal))
    (is-some (index-of? (var-get authorized-processors) processor))
)

(define-read-only (get-total-materials)
    (var-get total-materials)
)

(define-read-only (get-material-status (material-id (string-ascii 50)))
    (match (map-get? material-registry { material-id: material-id })
        material-data (some (get status material-data))
        none
    )
)

(define-read-only (get-materials-by-stage (stage uint))
    ;; This would need to be implemented with additional data structures in a real system
    ;; For simplicity, we'll return the stage number
    (if (and (>= stage STAGE_RECEIVED) (<= stage STAGE_COMPLETE))
        (some stage)
        none
    )
)

;; Public functions
(define-public (register-material 
    (material-id (string-ascii 50))
    (device-type (string-ascii 100))
    (brand-model (string-ascii 200))
    (weight uint)
)
    (begin
        ;; Validate input parameters
        (asserts! (> (len material-id) u0) ERR_INVALID_INPUT)
        (asserts! (> (len device-type) u0) ERR_INVALID_INPUT)
        (asserts! (> weight u0) ERR_INVALID_INPUT)
        
        ;; Check if material doesn't already exist
        (asserts! (is-none (map-get? material-registry { material-id: material-id })) ERR_ALREADY_EXISTS)
        
        ;; Register the material
        (map-set material-registry
            { material-id: material-id }
            {
                device-type: device-type,
                brand-model: brand-model,
                weight: weight,
                source: tx-sender,
                processor: none,
                current-stage: STAGE_RECEIVED,
                status: STATUS_ACTIVE,
                registration-block: stacks-block-height,
                last-updated: stacks-block-height
            }
        )
        
        ;; Record initial stage
        (map-set stage-history
            { material-id: material-id, stage: STAGE_RECEIVED }
            {
                processor: tx-sender,
                timestamp: stacks-block-height,
                notes: "Material registered and received",
                verified: true
            }
        )
        
        ;; Update total materials count
        (var-set total-materials (+ (var-get total-materials) u1))
        
        (ok material-id)
    )
)

(define-public (assign-processor (material-id (string-ascii 50)) (processor principal))
    (begin
        ;; Only contract owner or authorized processors can assign processors
        (asserts! (or (is-eq tx-sender CONTRACT_OWNER) (is-authorized-processor tx-sender)) ERR_NOT_AUTHORIZED)
        
        ;; Check if processor is authorized
        (asserts! (is-authorized-processor processor) ERR_NOT_AUTHORIZED)
        
        ;; Check if material exists
        (match (map-get? material-registry { material-id: material-id })
            material-data
            (begin
                ;; Update processor
                (map-set material-registry
                    { material-id: material-id }
                    (merge material-data { 
                        processor: (some processor),
                        last-updated: stacks-block-height
                    })
                )
                (ok processor)
            )
            ERR_NOT_FOUND
        )
    )
)

(define-public (update-processing-stage 
    (material-id (string-ascii 50)) 
    (new-stage uint) 
    (notes (string-ascii 500))
)
    (begin
        ;; Validate stage
        (asserts! (and (>= new-stage STAGE_RECEIVED) (<= new-stage STAGE_COMPLETE)) ERR_INVALID_STAGE)
        
        ;; Check if material exists
        (match (map-get? material-registry { material-id: material-id })
            material-data
            (let
                (
                    (current-processor (get processor material-data))
                )
                (begin
                    ;; Check authorization - either contract owner or assigned processor
                    (asserts! 
                        (or 
                            (is-eq tx-sender CONTRACT_OWNER)
                            (and 
                                (is-some current-processor)
                                (is-eq tx-sender (unwrap-panic current-processor))
                            )
                        ) 
                        ERR_NOT_AUTHORIZED
                    )
                    
                    ;; Update material stage
                    (map-set material-registry
                        { material-id: material-id }
                        (merge material-data { 
                            current-stage: new-stage,
                            last-updated: stacks-block-height
                        })
                    )
                    
                    ;; Record stage history
                    (map-set stage-history
                        { material-id: material-id, stage: new-stage }
                        {
                            processor: tx-sender,
                            timestamp: stacks-block-height,
                            notes: notes,
                            verified: false
                        }
                    )
                    
                    (ok new-stage)
                )
            )
            ERR_NOT_FOUND
        )
    )
)

(define-public (record-recovery 
    (material-id (string-ascii 50))
    (recovered-materials (list 20 (string-ascii 50)))
    (recovery-weight uint)
    (disposal-weight uint)
)
    (begin
        ;; Check if material exists
        (match (map-get? material-registry { material-id: material-id })
            material-data
            (let
                (
                    (total-weight (get weight material-data))
                    (recovery-rate (if (> total-weight u0) 
                        (/ (* recovery-weight u100) total-weight)
                        u0
                    ))
                )
                (begin
                    ;; Check authorization
                    (asserts! 
                        (or 
                            (is-eq tx-sender CONTRACT_OWNER)
                            (and 
                                (is-some (get processor material-data))
                                (is-eq tx-sender (unwrap-panic (get processor material-data)))
                            )
                        ) 
                        ERR_NOT_AUTHORIZED
                    )
                    
                    ;; Validate recovery data
                    (asserts! (<= (+ recovery-weight disposal-weight) total-weight) ERR_INVALID_INPUT)
                    
                    ;; Record recovery
                    (map-set recovery-records
                        { material-id: material-id }
                        {
                            recovered-materials: recovered-materials,
                            recovery-weight: recovery-weight,
                            recovery-rate: recovery-rate,
                            disposal-weight: disposal-weight,
                            recovery-processor: tx-sender,
                            completion-block: stacks-block-height
                        }
                    )
                    
                    ;; Update material status
                    (map-set material-registry
                        { material-id: material-id }
                        (merge material-data { 
                            status: STATUS_RECOVERED,
                            current-stage: STAGE_COMPLETE,
                            last-updated: stacks-block-height
                        })
                    )
                    
                    ;; Update total weight processed
                    (var-set total-weight-processed (+ (var-get total-weight-processed) total-weight))
                    
                    ;; Update processor performance
                    (update-processor-stats tx-sender recovery-rate total-weight)
                    
                    (ok recovery-rate)
                )
            )
            ERR_NOT_FOUND
        )
    )
)

;; Private function to update processor stats
(define-private (update-processor-stats (processor principal) (recovery-rate uint) (weight uint))
    (match (map-get? processor-performance { processor: processor })
        current-stats
        (let
            (
                (new-total (+ (get total-materials-processed current-stats) u1))
                (new-weight (+ (get total-weight-processed current-stats) weight))
                (new-avg-rate (/ (+ (* (get average-recovery-rate current-stats) (get total-materials-processed current-stats)) recovery-rate) new-total))
            )
            (map-set processor-performance
                { processor: processor }
                (merge current-stats {
                    total-materials-processed: new-total,
                    total-weight-processed: new-weight,
                    average-recovery-rate: new-avg-rate,
                    last-activity: stacks-block-height
                })
            )
        )
        ;; Initialize if no previous stats
        (map-set processor-performance
            { processor: processor }
            {
                total-materials-processed: u1,
                total-weight-processed: weight,
                average-recovery-rate: recovery-rate,
                materials-in-progress: u0,
                last-activity: stacks-block-height
            }
        )
    )
)

;; Administrative functions
(define-public (authorize-processor (processor principal))
    (begin
        ;; Only contract owner can authorize processors
        (asserts! (is-eq tx-sender CONTRACT_OWNER) ERR_NOT_AUTHORIZED)
        
        ;; Check if already authorized
        (asserts! (not (is-authorized-processor processor)) ERR_ALREADY_EXISTS)
        
        ;; Add to authorized processors list
        (let
            (
                (current-list (var-get authorized-processors))
                (new-list (unwrap! (as-max-len? (append current-list processor) u100) ERR_INVALID_INPUT))
            )
            (var-set authorized-processors new-list)
            (ok processor)
        )
    )
)

(define-public (verify-stage (material-id (string-ascii 50)) (stage uint))
    (begin
        ;; Only contract owner can verify stages
        (asserts! (is-eq tx-sender CONTRACT_OWNER) ERR_NOT_AUTHORIZED)
        
        ;; Check if stage history exists
        (match (map-get? stage-history { material-id: material-id, stage: stage })
            stage-data
            (begin
                ;; Mark as verified
                (map-set stage-history
                    { material-id: material-id, stage: stage }
                    (merge stage-data { verified: true })
                )
                (ok true)
            )
            ERR_NOT_FOUND
        )
    )
)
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

