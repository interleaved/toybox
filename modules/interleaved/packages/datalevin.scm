(define-module (interleaved packages datalevin)
  #:use-module (guix packages)
  #:use-module (guix download)
  #:use-module (guix gexp)
  #:use-module (guix utils)
  #:use-module (guix build-system gnu)
  #:use-module ((guix licenses) #:prefix license:)
  #:use-module (gnu packages base)
  #:use-module (gnu packages bash)
  #:use-module (gnu packages compression)
  #:use-module (gnu packages gcc)
  #:use-module (gnu packages java)
  #:export (make-datalevin))

;; Datalevin ships prebuilt artifacts per release: an arch-independent standalone
;; jar, and, for most releases, a native GraalVM dtlv binary per architecture.  One
;; package carries the jar and, when upstream ships one, the native binary.  One
;; dtlv wrapper runs the native binary for a fast command and the jar for the
;; long-lived server, and it falls back to the jar when no native binary is present.
;; Several versions coexist, so a consumer pins the dtlv that matches the database
;; it wrote.  See docs/adr/0018, and .scratch/refresh/issues/09 for the refresh.

(define %download-base
  "https://github.com/datalevin/datalevin/releases/download")

(define (make-datalevin version jar-hash native)
  "Return a datalevin package at VERSION.  JAR-HASH is the standalone jar's
nix-base32 sha256.  NATIVE is a list of (system asset-name nix-base32) rows, or the
empty list when upstream ships no native binary for this version.  The build host's
system selects the native row, and a jar-only version installs the wrapper with no
native binary."
  (let* ((sys (%current-system))
         (row (and (pair? native) (or (assoc sys native) (car native))))
         (loader (if (string-prefix? "aarch64" sys)
                     "ld-linux-aarch64.so.1"
                     "ld-linux-x86-64.so.2"))
         ;; The x86_64 native image needs x86-64-v3 (AVX2).  On a host that lacks
         ;; it, the wrapper falls back to the jar.  aarch64 needs no such guard.
         (native-check (if (string-prefix? "aarch64" sys)
                           ":"
                           "grep -qw avx2 /proc/cpuinfo 2>/dev/null"))
         (native-origin
          (and row
               (origin
                 (method url-fetch)
                 (uri (string-append %download-base "/" version "/" (cadr row)))
                 (file-name (cadr row))
                 (sha256 (base32 (caddr row)))))))
    (package
      (name "datalevin")
      (version version)
      (source
       (origin
         (method url-fetch)
         (uri (string-append %download-base "/" version
                             "/datalevin-" version "-standalone.jar"))
         (file-name (string-append "datalevin-" version "-standalone.jar"))
         (sha256 (base32 jar-hash))))
      (build-system gnu-build-system)
      (supported-systems '("x86_64-linux" "aarch64-linux"))
      (arguments
       (list
        #:tests? #f
        #:strip-binaries? #f
        #:validate-runpath? #f
        #:phases
        #~(modify-phases %standard-phases
            (delete 'configure)
            (delete 'build)
            ;; The binary is a stripped native image, so do not scan it for
            ;; shebangs to patch.
            (delete 'patch-source-shebangs)
            (delete 'patch-generated-file-shebangs)
            (delete 'patch-usr-bin-file)
            ;; The source is the jar, not an archive, so leave it unpacked.
            (replace 'unpack (lambda _ #t))
            ;; Install the jar, the native binary when present, and the dtlv
            ;; wrapper.  The wrapper runs serv on the jar, and every other command
            ;; on the native binary through the glibc loader.  A missing or
            ;; unrunnable native, or DATALEVIN_USE_JVM, routes to the jar.
            (replace 'install
              (lambda* (#:key source inputs outputs #:allow-other-keys)
                (let* ((out       (assoc-ref outputs "out"))
                       (bin       (string-append out "/bin"))
                       (libexec   (string-append out "/libexec/datalevin"))
                       (share     (string-append out "/share/datalevin"))
                       (native    (string-append libexec "/dtlv-native"))
                       (jarfile   (string-append share "/datalevin.jar"))
                       (native-src #$(or native-origin #f))
                       (glibc     (assoc-ref inputs "glibc"))
                       (gcc:lib   (assoc-ref inputs "gcc"))
                       (zlib      (assoc-ref inputs "zlib"))
                       (jdk       (assoc-ref inputs "openjdk"))
                       (bash      (assoc-ref inputs "bash-minimal"))
                       (libpath   (string-append glibc "/lib:" gcc:lib "/lib:"
                                                 zlib "/lib")))
                  (mkdir-p bin) (mkdir-p share)
                  (copy-file source jarfile)
                  (when native-src
                    (mkdir-p libexec)
                    (invoke #$(file-append unzip "/bin/unzip") "-q" native-src)
                    (copy-file "dtlv" native)
                    (chmod native #o555))
                  (call-with-output-file (string-append bin "/dtlv")
                    (lambda (p)
                      (format p "#!~a/bin/sh~%set -eu~%" bash)
                      (format p "JAR=\"~a\"~%NATIVE=\"~a\"~%" jarfile native)
                      (format p "run_jar() {~%  exec \"~a/bin/java\" \\~%" jdk)
                      (format p "    --add-opens=java.base/java.nio=ALL-UNNAMED \\~%")
                      (format p "    --add-opens=java.base/sun.nio.ch=ALL-UNNAMED \\~%")
                      (format p "    -jar \"$JAR\" \"$@\"~%}~%")
                      (format p "run_native() {~%  exec \"~a/lib/~a\" \\~%"
                              glibc #$loader)
                      (format p "    --library-path \"~a\" \\~%" libpath)
                      (format p "    --argv0 dtlv \"$NATIVE\" \"$@\"~%}~%")
                      (format p "native_ok() { ~a; }~%" #$native-check)
                      (format p "if [ -n \"${DATALEVIN_USE_JVM:-}\" ]; then run_jar \"$@\"; fi~%")
                      (format p "if [ \"${1:-}\" = serv ]; then run_jar \"$@\"; fi~%")
                      (format p "if [ -x \"$NATIVE\" ] && native_ok; then run_native \"$@\"; fi~%")
                      (format p "run_jar \"$@\"~%")))
                  (chmod (string-append bin "/dtlv") #o555)))))))
      (inputs
       (list glibc `(,gcc "lib") zlib openjdk21 bash-minimal))
      (native-inputs (list unzip))
      (synopsis "Datalevin command line tool, native binary and JVM server")
      (description
       "Datalevin is a simple durable Datalog database.  This package installs the
@command{dtlv} command line tool from the upstream prebuilt artifacts.  The
@command{dtlv} wrapper runs the native binary for a fast command, and runs the
standalone jar on the JVM for the long-lived server.  The channel ships several
versions, so a client selects one with @code{datalevin@@VERSION}.")
      (home-page "https://github.com/juji-io/datalevin")
      (license license:epl2.0))))

;; DATALEVIN-VERSIONS: the refresh inserts the newest make-datalevin below. The seed filled the rest. See docs/adr/0018.
(define-public datalevin-1.2.13
  (make-datalevin "1.2.13"
    "028gbcviwx2q6y5xx58y069y7c6va6vzjpfmj9zb973b955fsvpr"
    '(("x86_64-linux"  "dtlv-1.2.13-linux-amd64.zip" "0dnnyzlwry2gswfpa8vrj70wa5ganwb0vviyy5y9zh5dmrh7wqx7")
      ("aarch64-linux" "dtlv-1.2.13-linux-aarch64.zip" "1vy2vxzqlcygdsxls8kbjzjikvvpy7bqbryg35drk52l8mwzc8i9"))))

(define-public datalevin-1.2.12
  (make-datalevin "1.2.12"
    "0a7nmbbajkmchczqilkhqxpxjcgipshibg8pjrpww08k119kb5qb"
    '(("x86_64-linux"  "dtlv-1.2.12-linux-amd64.zip" "1mbni6809cv8wf069rvcxvx5zgc154r6scy0py8b4gp48w5arxcz")
      ("aarch64-linux" "dtlv-1.2.12-linux-aarch64.zip" "0bzxy86k1ckx7ydicfkn9s1pg5cp85wsyppsjd22nysmgx76kzly"))))

(define-public datalevin-1.2.11
  (make-datalevin "1.2.11"
    "18fvw1si2q9ihs1ivbvcwhhkg6rgnwl91hgh6aaiaxlnfmyyy8ad"
    '(("x86_64-linux"  "dtlv-1.2.11-linux-amd64.zip" "046lc0gbnhbnnpa92qb26a9n44il5j4q76psyyrb3dchcqr11jmv")
      ("aarch64-linux" "dtlv-1.2.11-linux-aarch64.zip" "037w6pff2nijyiii49aiadbnb3b7k9dhrz3im12jjh833mjq3h2c"))))

(define-public datalevin-1.2.10
  (make-datalevin "1.2.10"
    "04smc23yjnf46sc0h3wj5bnaivyiazi3kz7a6jdkxri281nvm2hf"
    '(("x86_64-linux"  "dtlv-1.2.10-ubuntu-22.04-amd64.zip" "1rgk1ly4mfghalbh69jqq5vzhkvpzrvcby915fjg5k59nvs1wb5l")
      ("aarch64-linux" "dtlv-1.2.10-ubuntu-24.04-arm-aarch64.zip" "10sh0kjjhwi6sg530hm3zczsjf3j05iw66rsm86ip1hrv3p6nkcb"))))

(define-public datalevin-1.2.9
  (make-datalevin "1.2.9"
    "00r6lixyvqfdj0d09pg7n935zrvmmw6gzmhnvfsny7v45mwa2vw2"
    '(("x86_64-linux"  "dtlv-1.2.9-ubuntu-22.04-amd64.zip" "0v9lfhlyvzb775zkym759qcskwvwg5wdc3qiv50096lmwynwxz9n")
      ("aarch64-linux" "dtlv-1.2.9-ubuntu-24.04-arm-aarch64.zip" "1v8majsfzjqdkvyfbvcba39fi4fjisr5w9jxgff8pmf8dh58336d"))))

(define-public datalevin-1.2.8
  (make-datalevin "1.2.8"
    "1sx80gv5h1h2gqk2bz3cs3fsx2w2p3ycy3bsiwh2bh32v2cwph9j"
    '(("x86_64-linux"  "dtlv-1.2.8-ubuntu-22.04-amd64.zip" "0z0gv0paiviqq9f6gq6zmw3f5hlq2a13s4axgn4931j7s58c640w")
      ("aarch64-linux" "dtlv-1.2.8-ubuntu-24.04-arm-aarch64.zip" "16qzk1m67sfyxj5wpdh9nlm83fbl1san99gx3pzscbg0k8fg7g47"))))

(define-public datalevin-1.2.7
  (make-datalevin "1.2.7"
    "0h6swrrxm4y3kiwlzsdvmpc42aicdvcxp7ivscgs7f8farlbsjzz"
    '(("x86_64-linux"  "dtlv-1.2.7-ubuntu-22.04-amd64.zip" "03bvxvgqs1cz2a9l2zifz4i971bjkgjnc1vid1lag7fwklf0v72k")
      ("aarch64-linux" "dtlv-1.2.7-ubuntu-24.04-arm-aarch64.zip" "1qgm17jq0zkkj9g72hip7hgh4h06lllj4dprxrbs18g669dinhzl"))))

(define-public datalevin-1.2.6
  (make-datalevin "1.2.6"
    "1c69af00az94jmqgaqcm9x3sx9pr0c2i6xz76isbcfxvh56lr90l"
    '(("x86_64-linux"  "dtlv-1.2.6-ubuntu-22.04-amd64.zip" "1spsaipww8znx4jg6kqkd6p7pg6zyxi6nj63q8d78yg40v1sg3rk")
      ("aarch64-linux" "dtlv-1.2.6-ubuntu-24.04-arm-aarch64.zip" "1i40dzghjxrmawgk9k0ydzvc84llnisvchsmljmx375kl4xjha4y"))))

(define-public datalevin-1.2.5
  (make-datalevin "1.2.5"
    "1b5ka2mnj701njr7nzvx071i3fn3qr5spwv0cigd0a22mqa2j9cs"
    '(("x86_64-linux"  "dtlv-1.2.5-ubuntu-22.04-amd64.zip" "1hcpwzvvmk2wbxrcinmvk1dbgpk8v78sy8r9gpb8fd99sqzdj711")
      ("aarch64-linux" "dtlv-1.2.5-ubuntu-24.04-arm-aarch64.zip" "0zdg9dm6aqxw2niqxc9m63hpaycyj126ddi1gm2yrl0rkhpqdvcf"))))

(define-public datalevin-1.2.4
  (make-datalevin "1.2.4"
    "1pznsbrfzwlpzvp9y8r2hbxbb475g458bzkaw16q9y747ay70n1x"
    '(("x86_64-linux"  "dtlv-1.2.4-ubuntu-22.04-amd64.zip" "1q2l6465h3pzpc35mmh94dcjh1w31dk6p4iwihj9ny630fccffib")
      ("aarch64-linux" "dtlv-1.2.4-ubuntu-24.04-arm-aarch64.zip" "07z6xnb0bvh7iivx1qik4cxdi9hqklq4vikb223h2p8132jq4dvf"))))

(define-public datalevin-1.2.3
  (make-datalevin "1.2.3"
    "15mspz103w9j0c1xzyix7ksm70qr2m16nlmwnx6199iw11w3rh44"
    '(("x86_64-linux"  "dtlv-1.2.3-ubuntu-22.04-amd64.zip" "1nm9jnph2wswcykj9d4vm9x5bjddclrf479zvw3xxlq5v97pcmck")
      ("aarch64-linux" "dtlv-1.2.3-ubuntu-24.04-arm-aarch64.zip" "0ak2bhj4pjb1sijswab7rvnj6lkiw5hs8zfs6cbaz3wr9hyfwsdl"))))

(define-public datalevin-1.2.2
  (make-datalevin "1.2.2"
    "0kdm64i06xqkmns1izazn6caidlh69w8p1j2psmjlhw11kpnks38"
    '(("x86_64-linux"  "dtlv-1.2.2-ubuntu-22.04-amd64.zip" "1fzdr5nzkgzxsm8an7lv7laa9z470iwmjzdfcaxdx9nrhf0rp7sx")
      ("aarch64-linux" "dtlv-1.2.2-ubuntu-24.04-arm-aarch64.zip" "07cd0vkpzvl3c4g46cw6vha7nzr4xdr68x7z4p4rnq83wfnq1ncb"))))

(define-public datalevin-1.2.1
  (make-datalevin "1.2.1"
    "150gbng0ywpgyhb7m947mzrm1bvlpi1qr14r4sdk8zf7xmp61p6i"
    '(("x86_64-linux"  "dtlv-1.2.1-ubuntu-22.04-amd64.zip" "037d9ik0ayxkrd59yi2l6jw5x6g0hy7spngiqry831g9v9z2mvhc")
      ("aarch64-linux" "dtlv-1.2.1-ubuntu-24.04-arm-aarch64.zip" "1afpv5rm50220bqsa0v8py0himj90pil9bb8hsqa13iydpf3rak6"))))

(define-public datalevin-1.2.0
  (make-datalevin "1.2.0"
    "0xn9w172lnkcbf1zcl2z5pmwg9mgnm86grgbp27j9gnmaqhmxg7s"
    '()))

(define-public datalevin-1.1.0
  (make-datalevin "1.1.0"
    "0l56qgls1ayyfvb261a06657v7ndn7w7g2cad3l0igqwz11njlvl"
    '(("x86_64-linux"  "dtlv-1.1.0-ubuntu-22.04-amd64.zip" "0ah0qmqji67q2ap008lc321ylppiplpygkka770zsngbila8qi8x")
      ("aarch64-linux" "dtlv-1.1.0-ubuntu-24.04-arm-aarch64.zip" "0q7y684ayk56fvj4wf6qgcc0kzrc54ajpw8y3y815cw51nkwr2g0"))))

(define-public datalevin-1.0.2
  (make-datalevin "1.0.2"
    "0yvn50qs707k4rbynfwpdmks0j7dl45ijndch2n3m2vq0nqri19c"
    '(("x86_64-linux"  "dtlv-1.0.2-ubuntu-22.04-amd64.zip" "1l4n2n6vn1rb3cnlbkis90aawzw6j6j3zx9cg74li4y2lsfg8djk")
      ("aarch64-linux" "dtlv-1.0.2-ubuntu-24.04-arm-aarch64.zip" "0j1q2ci2x5yy36wl5b95yb0dflh5waibms2zq0qi98w5g4406w28"))))

(define-public datalevin-1.0.1
  (make-datalevin "1.0.1"
    "1hm5n03xslpw8i5fnqsipz5ddkifmdm5s9dkhqk3bpmvg4011a5b"
    '(("x86_64-linux"  "dtlv-1.0.1-ubuntu-22.04-amd64.zip" "0vdl4abhr0ldjiwwpjsw622qbwawrabm39p65k84l8hlbbfxypj0")
      ("aarch64-linux" "dtlv-1.0.1-ubuntu-24.04-arm-aarch64.zip" "1cj72dxggfd67pcl67h47pdb93j8fibkdnpygaap6lrm8g8zmrdd"))))

(define-public datalevin-1.0.0
  (make-datalevin "1.0.0"
    "1nfhzwpikcw7iq24gpq510z4mzc8r868xb0blqhz101awprdqg3g"
    '(("x86_64-linux"  "dtlv-1.0.0-ubuntu-22.04-amd64.zip" "0b0jgq6ncsbasc8mnfxxjdz4lcl1lhq4d15msp3pqr3fy96s0nfk")
      ("aarch64-linux" "dtlv-1.0.0-ubuntu-24.04-arm-aarch64.zip" "0ra598vakwhsi2w5gjbrfg01cdv0qgs48qp9wxkxr2rqpg0m523i"))))

