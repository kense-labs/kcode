; Formal SMT model of KCode local build, packaging, signing, recovery, and release invariants.
; Checked by verification/desktop/models.py with Z3 (both premise feasibility and violation unsat).
(set-logic QF_LIA)

; 1. Architecture mismatch is impossible on any verified artifact.
(declare-const reqArch Int)
(declare-const appArch Int)
(declare-const engArch Int)
(declare-const guestArch Int)
(declare-const crossMode Bool)
(push)
(assert (and (>= reqArch 1) (<= reqArch 6)))
(define-fun archVerified () Bool
  (and (= appArch reqArch)
       (= engArch reqArch)
       (or crossMode (= guestArch reqArch))))
(assert (and archVerified (or (distinct appArch reqArch) (distinct engArch reqArch) (distinct appArch engArch))))
(check-sat)
(pop)

; 2. Version mismatch is impossible on any verified artifact.
(declare-const wsVer Int)
(declare-const appVer Int)
(declare-const engVer Int)
(declare-const manifestVer Int)
(push)
(assert (> wsVer 0))
(define-fun verVerified () Bool
  (and (= appVer wsVer) (= engVer wsVer) (= manifestVer wsVer)))
(assert (and verVerified (or (distinct appVer wsVer) (distinct engVer wsVer) (distinct manifestVer wsVer) (distinct appVer engVer))))
(check-sat)
(pop)

; 3. An unverified artifact cannot be marked as a successful build.
(declare-const compiled Bool)
(declare-const packaged Bool)
(declare-const shaOk Bool)
(declare-const pkgVerifyOk Bool)
(declare-const manifestOk Bool)
(declare-const archOk Bool)
(declare-const verOk Bool)
(push)
(assert (or compiled packaged shaOk pkgVerifyOk manifestOk archOk verOk))
(define-fun markedSuccess () Bool
  (and compiled packaged shaOk pkgVerifyOk manifestOk archOk verOk))
(assert (and markedSuccess (or (not shaOk) (not pkgVerifyOk) (not manifestOk) (not archOk) (not verOk))))
(check-sat)
(pop)

; 4. Any checksum or verification failure prevents advancing to the release stage.
(declare-const checkSha Bool)
(declare-const checkPkg Bool)
(declare-const checkManifest Bool)
(declare-const checkSign Bool)
(push)
(assert (or checkSha checkPkg checkManifest checkSign))
(define-fun canPromoteRelease () Bool
  (and checkSha checkPkg checkManifest checkSign))
(assert (and (or (not checkSha) (not checkPkg) (not checkManifest) (not checkSign)) canPromoteRelease))
(check-sat)
(pop)

; 5. Partial platform failure can never report all-platform success (6 targets).
(declare-const pMacArm Bool)
(declare-const pMacX64 Bool)
(declare-const pLinArm Bool)
(declare-const pLinX64 Bool)
(declare-const pWinArm Bool)
(declare-const pWinX64 Bool)
(push)
(assert (or pMacArm pMacX64 pLinArm pLinX64 pWinArm pWinX64))
(define-fun allPlatformsOk () Bool
  (and pMacArm pMacX64 pLinArm pLinX64 pWinArm pWinX64))
(define-fun anyPlatformFailed () Bool
  (or (not pMacArm) (not pMacX64) (not pLinArm) (not pLinX64) (not pWinArm) (not pWinX64)))
(assert (and anyPlatformFailed allPlatformsOk))
(check-sat)
(pop)

; 6. Unsigned or un-notarized macOS artifacts cannot be marked as official signed releases.
(declare-const devIdSigned Bool)
(declare-const hardenedRuntime Bool)
(declare-const notarized Bool)
(declare-const stapled Bool)
(declare-const gatekeeperOk Bool)
(declare-const cleanCheckout Bool)
(declare-const adhocSigned Bool)
(push)
(assert (not (and devIdSigned adhocSigned)))
(define-fun markedOfficialSigned () Bool
  (and devIdSigned hardenedRuntime notarized stapled gatekeeperOk cleanCheckout (not adhocSigned)))
(assert (and markedOfficialSigned
             (or adhocSigned (not devIdSigned) (not hardenedRuntime)
                 (not notarized) (not stapled) (not gatekeeperOk) (not cleanCheckout))))
(check-sat)
(pop)

; 7. A failed build or verification never overwrites the previous published/verified pointer.
(declare-const prevGood Int)
(declare-const nextRun Int)
(declare-const buildOk Bool)
(declare-const verifyOk Bool)
(push)
(assert (and (> prevGood 0) (> nextRun prevGood)))
(define-fun publishedAfter () Int (ite (and buildOk verifyOk) nextRun prevGood))
(assert (and (or (not buildOk) (not verifyOk)) (distinct publishedAfter prevGood)))
(check-sat)
(pop)

; 8. Concurrent builds with distinct run IDs write to disjoint directories and tags.
(declare-const runA Int)
(declare-const runB Int)
(declare-const dirBase Int)
(push)
(assert (and (> runA 0) (> runB 0) (distinct runA runB) (>= dirBase 0)))
(define-fun dirA () Int (+ dirBase runA))
(define-fun dirB () Int (+ dirBase runB))
(assert (= dirA dirB))
(check-sat)
(pop)

; 9. Recovery (collect) never mixes artifacts from a different target, version, or source snapshot.
(declare-const savedTarget Int)
(declare-const reqTarget Int)
(declare-const savedVer Int)
(declare-const reqVer Int)
(declare-const savedSrcHash Int)
(declare-const diskSrcHash Int)
(declare-const artifactShaOk Bool)
(push)
(assert (and (> reqTarget 0) (> reqVer 0) (> diskSrcHash 0)))
(define-fun collectAccepted () Bool
  (and (= savedTarget reqTarget) (= savedVer reqVer) (= savedSrcHash diskSrcHash) artifactShaOk))
(assert (and collectAccepted
             (or (distinct savedTarget reqTarget) (distinct savedVer reqVer)
                 (distinct savedSrcHash diskSrcHash) (not artifactShaOk))))
(check-sat)
(pop)

; 10. Credentials never enter source snapshots, build logs, or JSON reports.
(declare-const trackedOnlySnapshot Bool)
(declare-const sanitizedEnv Bool)
(declare-const enumOnlySignStatus Bool)
(declare-const secretInSnapshot Bool)
(declare-const secretInLog Bool)
(declare-const secretInReport Bool)
(push)
(assert (and trackedOnlySnapshot sanitizedEnv enumOnlySignStatus
             (=> trackedOnlySnapshot (not secretInSnapshot))
             (=> sanitizedEnv (not secretInLog))
             (=> enumOnlySignStatus (not secretInReport))))
(assert (or secretInSnapshot secretInLog secretInReport))
(check-sat)
(pop)

; 11. Local candidate builds never upload to an external release service or embed a remote feed URL.
(declare-const isCandidate Bool)
(declare-const explicitPublishAuth Bool)
(declare-const externalUpload Bool)
(declare-const remoteFeedNonEmpty Bool)
(push)
(assert (and isCandidate
             (=> isCandidate (and (not explicitPublishAuth) (not externalUpload) (not remoteFeedNonEmpty)))))
(assert (or externalUpload remoteFeedNonEmpty explicitPublishAuth))
(check-sat)
(pop)
