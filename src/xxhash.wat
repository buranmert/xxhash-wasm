(module
  (memory (export "mem") 1)

  ;; XXH3 (used by the 128-bit variant) needs a 192 byte "secret" and some
  ;; scratch space. Those live in a fixed region at the start of the linear
  ;; memory, so callers must place their input at $DATA_OFFSET or later.
  ;; The layout is mirrored by RESERVED_BYTES in xxhash.js.
  (global $SECRET i32 (i32.const 0))          ;;   0..191  default secret (XXH3_kSecret)
  (global $CUSTOM_SECRET i32 (i32.const 192)) ;; 192..383  secret derived from a seed
  (global $ACC i32 (i32.const 384))           ;; 384..447  accumulator lanes
  (global $LAST_STRIPE i32 (i32.const 448))   ;; 448..511  last stripe of a streamed digest
  (global $NB_STRIPES i32 (i32.const 512))    ;; 512..515  stripe counter of a streamed digest
  (global (export "dataOffset") i32 (i32.const 576))

  ;; XXH3_kSecret, copied verbatim from xxhash.h.
  (data (i32.const 0)
    "\b8\fe\6c\39\23\a4\4b\be\7c\01\81\2c\f7\21\ad\1c"
    "\de\d4\6d\e9\83\90\97\db\72\40\a4\a4\b7\b3\67\1f"
    "\cb\79\e6\4e\cc\c0\e5\78\82\5a\d0\7d\cc\ff\72\21"
    "\b8\08\46\74\f7\43\24\8e\e0\35\90\e6\81\3a\26\4c"
    "\3c\28\52\bb\91\c3\00\cb\88\d0\65\8b\1b\53\2e\a3"
    "\71\64\48\97\a2\0d\f9\4e\38\19\ef\46\a9\de\ac\d8"
    "\a8\fa\76\3f\e3\9c\34\3f\f9\dc\bb\c7\c7\0b\4f\1d"
    "\8a\51\e0\4b\cd\b4\59\31\c8\9f\7e\c9\d9\78\73\64"
    "\ea\c5\ac\83\34\d3\eb\c3\c5\81\a0\ff\fa\13\63\eb"
    "\17\0d\dd\51\b7\f0\da\49\d3\16\55\26\29\d4\68\9e"
    "\2b\16\be\58\7d\47\a1\fc\8f\f8\b8\d1\7a\d0\31\ce"
    "\45\cb\3a\8f\95\16\04\28\af\d7\fb\ca\bb\4b\40\7e")

  (global $PRIME32_1 i32 (i32.const 2654435761))
  (global $PRIME32_2 i32 (i32.const 2246822519))
  (global $PRIME32_3 i32 (i32.const 3266489917))
  (global $PRIME32_4 i32 (i32.const 668265263))
  (global $PRIME32_5 i32 (i32.const 374761393))

  (global $PRIME64_1 i64 (i64.const 11400714785074694791))
  (global $PRIME64_2 i64 (i64.const 14029467366897019727))
  (global $PRIME64_3 i64 (i64.const  1609587929392839161))
  (global $PRIME64_4 i64 (i64.const  9650029242287828579))
  (global $PRIME64_5 i64 (i64.const  2870177450012600261))

  ;; The two extra primes XXH3 mixes with, PRIME_MX1 and PRIME_MX2.
  (global $PRIME_MX1 i64 (i64.const 0x165667919E3779F9))
  (global $PRIME_MX2 i64 (i64.const 0x9FB21C651E98DF25))

  ;; State offsets for XXH32 state structs
  (global $SO_32_TOTAL_LEN i32 (i32.const 0))
  (global $SO_32_LARGE_LEN i32 (i32.const 4))
  (global $SO_32_V1 i32 (i32.const 8))
  (global $SO_32_V2 i32 (i32.const 12))
  (global $SO_32_V3 i32 (i32.const 16))
  (global $SO_32_V4 i32 (i32.const 20))
  (global $SO_32_MEM32 i32 (i32.const 24))
  (global $SO_32_MEMSIZE i32 (i32.const 40))

  ;; State offsets for XXH64 state structs
  (global $SO_64_TOTAL_LEN i32 (i32.const 0))
  (global $SO_64_V1 i32 (i32.const 8))
  (global $SO_64_V2 i32 (i32.const 16))
  (global $SO_64_V3 i32 (i32.const 24))
  (global $SO_64_V4 i32 (i32.const 32))
  (global $SO_64_MEM64 i32 (i32.const 40))
  (global $SO_64_MEMSIZE i32 (i32.const 72))

  ;; State offsets for XXH3-128 state structs
  (global $SO_128_ACC i32 (i32.const 0))            ;;   0..63   8 accumulator lanes
  (global $SO_128_SECRET i32 (i32.const 64))        ;;  64..255  secret derived from the seed
  (global $SO_128_BUFFER i32 (i32.const 256))       ;; 256..511  internal buffer
  (global $SO_128_BUFFERED_SIZE i32 (i32.const 512))
  (global $SO_128_NB_STRIPES_SO_FAR i32 (i32.const 516))
  (global $SO_128_TOTAL_LEN i32 (i32.const 520))
  (global $SO_128_SEED i32 (i32.const 528))

  ;; Accumulators for the 17..240 byte XXH3-128 paths. These are held in globals
  ;; rather than locals because $mix32B updates both halves at once and wasm
  ;; functions return a single value.
  (global $accLo (mut i64) (i64.const 0))
  (global $accHi (mut i64) (i64.const 0))

  (func (export "xxh32") (param $ptr i32) (param $len i32) (param $seed i32) (result i32)
        (local $h32 i32)
        (local $end i32)
        (local $limit i32)
        (local $v1 i32)
        (local $v2 i32)
        (local $v3 i32)
        (local $v4 i32)
        (local.set $end (i32.add (local.get $ptr) (local.get $len)))
        (if
          (i32.ge_u (local.get $len) (i32.const 16))
          (then
            (local.set $limit (i32.sub (local.get $end) (i32.const 16)))
            (local.set $v1 (i32.add (i32.add (local.get $seed) (global.get $PRIME32_1)) (global.get $PRIME32_2)))
            (local.set $v2 (i32.add (local.get $seed) (global.get $PRIME32_2)))
            (local.set $v3 (i32.add (local.get $seed) (i32.const 0)))
            (local.set $v4 (i32.sub (local.get $seed) (global.get $PRIME32_1)))
            ;; For every chunk of 4 words, so 4 * 32bits = 16 bytes
            (loop $4words-loop
                  (local.set $v1 (call $round32 (local.get $v1) (i32.load (local.get $ptr))))
                  (local.set $ptr (i32.add (local.get $ptr) (i32.const 4)))
                  (local.set $v2 (call $round32 (local.get $v2) (i32.load (local.get $ptr))))
                  (local.set $ptr (i32.add (local.get $ptr) (i32.const 4)))
                  (local.set $v3 (call $round32 (local.get $v3) (i32.load (local.get $ptr))))
                  (local.set $ptr (i32.add (local.get $ptr) (i32.const 4)))
                  (local.set $v4 (call $round32 (local.get $v4) (i32.load (local.get $ptr))))
                  (local.set $ptr (i32.add (local.get $ptr) (i32.const 4)))
                  (br_if $4words-loop (i32.le_u (local.get $ptr) (local.get $limit))))
            (local.set $h32 (i32.add
                              (i32.rotl (local.get $v1) (i32.const 1))
                              (i32.add
                                (i32.rotl (local.get $v2) (i32.const 7))
                                (i32.add
                                  (i32.rotl (local.get $v3) (i32.const 12))
                                  (i32.rotl (local.get $v4) (i32.const 18)))))))
          ;; else block, when input is smaller than 16 bytes
          (else (local.set $h32 (i32.add (local.get $seed) (global.get $PRIME32_5)))))
        (local.set $h32 (i32.add (local.get $h32) (local.get $len)))
        (call $finalize32 (local.get $h32) (local.get $ptr) (i32.and (local.get $len) (i32.const 15))))

  (func $finalize32 (param $h32 i32) (param $ptr i32) (param $len i32) (result i32)
        (local $end i32)
        (local.set $end (i32.add (local.get $ptr) (local.get $len)))
        ;; For the remaining words not covered above, either 0, 1, 2 or 3
        (block $exit-remaining-words
               (loop $remaining-words-loop
                     (br_if $exit-remaining-words (i32.gt_u (i32.add (local.get $ptr) (i32.const 4)) (local.get $end)))
                     (local.set $h32 (i32.add (local.get $h32) (i32.mul (i32.load (local.get $ptr)) (global.get $PRIME32_3))))
                     (local.set $h32 (i32.mul (i32.rotl (local.get $h32) (i32.const 17)) (global.get $PRIME32_4)))
                     (local.set $ptr (i32.add (local.get $ptr) (i32.const 4)))
                     (br $remaining-words-loop)))
        ;; For the remaining bytes that didn't make a whole word,
        ;; either 0, 1, 2 or 3 bytes, as 4bytes = 32bits = 1 word.
        (block $exit-remaining-bytes
               (loop $remaining-bytes-loop
                     (br_if $exit-remaining-bytes (i32.ge_u (local.get $ptr) (local.get $end)))
                     (local.set $h32 (i32.add (local.get $h32) (i32.mul (i32.load8_u (local.get $ptr)) (global.get $PRIME32_5))))
                     (local.set $h32 (i32.mul (i32.rotl (local.get $h32) (i32.const 11)) (global.get $PRIME32_1)))
                     (local.set $ptr (i32.add (local.get $ptr) (i32.const 1)))
                     (br $remaining-bytes-loop)))
        (local.set $h32 (i32.xor (local.get $h32) (i32.shr_u (local.get $h32) (i32.const 15))))
        (local.set $h32 (i32.mul (local.get $h32) (global.get $PRIME32_2)))
        (local.set $h32 (i32.xor (local.get $h32) (i32.shr_u (local.get $h32) (i32.const 13))))
        (local.set $h32 (i32.mul (local.get $h32) (global.get $PRIME32_3)))
        (local.set $h32 (i32.xor (local.get $h32) (i32.shr_u (local.get $h32) (i32.const 16))))
        (local.get $h32))

  (func $round32 (param $seed i32) (param $value i32) (result i32)
        (local.set $seed (i32.add  (local.get $seed) (i32.mul (local.get $value) (global.get $PRIME32_2))))
        (local.set $seed (i32.rotl (local.get $seed) (i32.const 13)))
        (local.set $seed (i32.mul (local.get $seed) (global.get $PRIME32_1)))
        (local.get $seed))

  ;; Initialize a XXH32 state struct
  (func (export "init32") (param $statePtr i32) (param $seed i32)
        (i32.store 
          (i32.add (local.get $statePtr) (global.get $SO_32_V1))
          (i32.add (i32.add (local.get $seed) (global.get $PRIME32_1)) (global.get $PRIME32_2)))
        (i32.store 
          (i32.add (local.get $statePtr) (global.get $SO_32_V2))
          (i32.add (local.get $seed) (global.get $PRIME32_2)))
        (i32.store
          (i32.add (local.get $statePtr) (global.get $SO_32_V3))
          (local.get $seed))
        (i32.store 
          (i32.add (local.get $statePtr) (global.get $SO_32_V4))
          (i32.sub (local.get $seed) (global.get $PRIME32_1))))

  ;; Update a XXH32 State struct with the provided input bytes
  (func (export "update32") (param $statePtr i32) (param $inputPtr i32) (param $len i32)
        (local $end i32)
        (local $limit i32)
        (local $mem32Ptr i32)
        (local $initial-memsize i32)
        (local $largeLenPtr i32)
        (local $totalLenPtr i32)
        (local $v1 i32)
        (local $v2 i32)
        (local $v3 i32)
        (local $v4 i32)
        (local.set $end (i32.add (local.get $inputPtr) (local.get $len)))
        (local.set $mem32Ptr (i32.add (local.get $statePtr) (global.get $SO_32_MEM32)))
        (local.set $largeLenPtr (i32.add (local.get $statePtr) (global.get $SO_32_LARGE_LEN)))
        (local.set $totalLenPtr (i32.add (local.get $statePtr) (global.get $SO_32_TOTAL_LEN)))
        (local.set $initial-memsize (i32.load (i32.add (local.get $statePtr) (global.get $SO_32_MEMSIZE))))
        (i32.store (local.get $totalLenPtr) (i32.add (i32.load (local.get $totalLenPtr)) (local.get $len)))
        (i32.store 
          (local.get $largeLenPtr)
          (i32.or 
            (i32.load (local.get $largeLenPtr))
            (i32.or 
              (i32.ge_u (local.get $len) (i32.const 16)) 
              (i32.ge_u (i32.load (local.get $totalLenPtr)) (i32.const 16)))))
        (if (i32.lt_u
          (i32.add (local.get $len) (local.get $initial-memsize))
          (i32.const 16))
          (then
            (memory.copy
              (i32.add (local.get $mem32Ptr) (local.get $initial-memsize))
              (local.get $inputPtr)
              (local.get $len))
            (i32.store 
              (i32.add (local.get $statePtr) (global.get $SO_32_MEMSIZE))
              (i32.add (local.get $initial-memsize) (local.get $len)))
            (return)))
        (if (i32.ne (local.get $initial-memsize) (i32.const 0))
          (then
            (memory.copy
              (i32.add (local.get $mem32Ptr) (local.get $initial-memsize))
              (local.get $inputPtr)
              (i32.sub (i32.const 16) (local.get $initial-memsize)))
            (i32.store 
              (i32.add (local.get $statePtr) (global.get $SO_32_V1))
              (call $round32
                (i32.load (i32.add (local.get $statePtr) (global.get $SO_32_V1)))
                (i32.load (local.get $mem32Ptr))))
            (i32.store 
              (i32.add (local.get $statePtr) (global.get $SO_32_V2))
              (call $round32
                (i32.load (i32.add (local.get $statePtr) (global.get $SO_32_V2)))
                (i32.load (i32.add (local.get $mem32Ptr) (i32.const 4)))))
            (i32.store 
              (i32.add (local.get $statePtr) (global.get $SO_32_V3))
              (call $round32
                (i32.load (i32.add (local.get $statePtr) (global.get $SO_32_V3)))
                (i32.load (i32.add (local.get $mem32Ptr) (i32.const 8)))))
            (i32.store 
              (i32.add (local.get $statePtr) (global.get $SO_32_V4))
              (call $round32
                (i32.load (i32.add (local.get $statePtr) (global.get $SO_32_V4)))
                (i32.load (i32.add (local.get $mem32Ptr) (i32.const 12)))))
            (local.set $inputPtr (i32.add (local.get $inputPtr) (i32.sub (i32.const 16) (local.get $initial-memsize))))
            (i32.store (i32.add (local.get $statePtr) (global.get $SO_32_MEMSIZE)) (i32.const 0))))
        (if (i32.le_u (local.get $inputPtr) (i32.sub (local.get $end) (i32.const 16)))
          (then
            (local.set $limit (i32.sub (local.get $end) (i32.const 16)))
            (local.set $v1 (i32.load (i32.add (local.get $statePtr) (global.get $SO_32_V1))))
            (local.set $v2 (i32.load (i32.add (local.get $statePtr) (global.get $SO_32_V2))))
            (local.set $v3 (i32.load (i32.add (local.get $statePtr) (global.get $SO_32_V3))))
            (local.set $v4 (i32.load (i32.add (local.get $statePtr) (global.get $SO_32_V4))))
            (loop $update-loop
              (local.set $v1 (call $round32 (local.get $v1) (i32.load (local.get $inputPtr))))
              (local.set $inputPtr (i32.add (local.get $inputPtr) (i32.const 4)))
              (local.set $v2 (call $round32 (local.get $v2) (i32.load (local.get $inputPtr))))
              (local.set $inputPtr (i32.add (local.get $inputPtr) (i32.const 4)))
              (local.set $v3 (call $round32 (local.get $v3) (i32.load (local.get $inputPtr))))
              (local.set $inputPtr (i32.add (local.get $inputPtr) (i32.const 4)))
              (local.set $v4 (call $round32 (local.get $v4) (i32.load (local.get $inputPtr))))
              (local.set $inputPtr (i32.add (local.get $inputPtr) (i32.const 4)))
              (br_if $update-loop (i32.le_u (local.get $inputPtr) (local.get $limit))))
            (i32.store (i32.add (local.get $statePtr) (global.get $SO_32_V1)) (local.get $v1))
            (i32.store (i32.add (local.get $statePtr) (global.get $SO_32_V2)) (local.get $v2))
            (i32.store (i32.add (local.get $statePtr) (global.get $SO_32_V3)) (local.get $v3))
            (i32.store (i32.add (local.get $statePtr) (global.get $SO_32_V4)) (local.get $v4))))
        (if (i32.lt_u (local.get $inputPtr) (local.get $end))
          (then
            (memory.copy
              (local.get $mem32Ptr)
              (local.get $inputPtr)
              (i32.sub (local.get $end) (local.get $inputPtr)))
            (i32.store (i32.add (local.get $statePtr) (global.get $SO_32_MEMSIZE))
              (i32.sub (local.get $end) (local.get $inputPtr))))))

  ;; Digest an XXH32 State struct into a hash value
  (func (export "digest32") (param $ptr i32) (result i32)
        (local $h32 i32)
        (local $v1 i32)
        (local $v2 i32)
        (local $v3 i32)
        (local $v4 i32)
        (local.set $v3 (i32.load (i32.add (local.get $ptr) (global.get $SO_32_V3))))
        (if (i32.ne (i32.load (i32.add (local.get $ptr) (global.get $SO_32_LARGE_LEN))) (i32.const 0))
          (then
            (local.set $v1 (i32.load (i32.add (local.get $ptr) (global.get $SO_32_V1))))
            (local.set $v2 (i32.load (i32.add (local.get $ptr) (global.get $SO_32_V2))))
            (local.set $v4 (i32.load (i32.add (local.get $ptr) (global.get $SO_32_V4))))
            (local.set $h32 (i32.add
                              (i32.rotl (local.get $v1) (i32.const 1))
                              (i32.add
                                (i32.rotl (local.get $v2) (i32.const 7))
                                  (i32.add
                                    (i32.rotl (local.get $v3) (i32.const 12))
                                    (i32.rotl (local.get $v4) (i32.const 18)))))))
          (else (local.set $h32 (i32.add (local.get $v3) (global.get $PRIME32_5)))))
        (local.set $h32 (i32.add 
          (local.get $h32) 
          (i32.load (i32.add (local.get $ptr) (global.get $SO_32_TOTAL_LEN)))))
        (call $finalize32
          (local.get $h32)
          (i32.add (local.get $ptr) (global.get $SO_32_MEM32))
          (i32.load (i32.add (local.get $ptr) (global.get $SO_32_MEMSIZE)))))

  ;; This is the actual WebAssembly implementation for one-shot XXH64.
  ;; $ptr indicates the beginning of the memory where the to-be-hashed data is stored.
  ;; $len is the length of the data.
  ;; $seed is the seed to be used in the hash invocation
  (func (export "xxh64") (param $ptr i32) (param $len i32) (param $seed i64) (result i64)
        (local $h64 i64)
        (local $end i32)
        (local $limit i32)
        (local $v1 i64)
        (local $v2 i64)
        (local $v3 i64)
        (local $v4 i64)
        (local.set $end (i32.add (local.get $ptr) (local.get $len)))
        (if
          (i32.ge_u (local.get $len) (i32.const 32))
          (then
            (local.set $limit (i32.sub (local.get $end) (i32.const 32)))
            (local.set $v1 (i64.add (i64.add (local.get $seed) (global.get $PRIME64_1)) (global.get $PRIME64_2)))
            (local.set $v2 (i64.add (local.get $seed) (global.get $PRIME64_2)))
            (local.set $v3 (i64.add (local.get $seed) (i64.const 0)))
            (local.set $v4 (i64.sub (local.get $seed) (global.get $PRIME64_1)))
            ;; For every chunk of 4 words, so 4 * 64bits = 32 bytes
            (loop $4words-loop
                  (local.set $v1 (call $round64 (local.get $v1) (i64.load (local.get $ptr))))
                  (local.set $ptr (i32.add (local.get $ptr) (i32.const 8)))
                  (local.set $v2 (call $round64 (local.get $v2) (i64.load (local.get $ptr))))
                  (local.set $ptr (i32.add (local.get $ptr) (i32.const 8)))
                  (local.set $v3 (call $round64 (local.get $v3) (i64.load (local.get $ptr))))
                  (local.set $ptr (i32.add (local.get $ptr) (i32.const 8)))
                  (local.set $v4 (call $round64 (local.get $v4) (i64.load (local.get $ptr))))
                  (local.set $ptr (i32.add (local.get $ptr) (i32.const 8)))
                  (br_if $4words-loop (i32.le_u (local.get $ptr) (local.get $limit))))
            (local.set $h64 (i64.add
                              (i64.rotl (local.get $v1) (i64.const 1))
                              (i64.add
                                (i64.rotl (local.get $v2) (i64.const 7))
                                (i64.add
                                  (i64.rotl (local.get $v3) (i64.const 12))
                                  (i64.rotl (local.get $v4) (i64.const 18))))))
            (local.set $h64 (call $merge-round64 (local.get $h64) (local.get $v1)))
            (local.set $h64 (call $merge-round64 (local.get $h64) (local.get $v2)))
            (local.set $h64 (call $merge-round64 (local.get $h64) (local.get $v3)))
            (local.set $h64 (call $merge-round64 (local.get $h64) (local.get $v4))))
          ;; else block, when input is smaller than 32 bytes
          (else (local.set $h64 (i64.add (local.get $seed) (global.get $PRIME64_5)))))
        (local.set $h64 (i64.add (local.get $h64) (i64.extend_i32_u (local.get $len))))
        (call $finalize64 (local.get $h64) (local.get $ptr) (i32.and (local.get $len) (i32.const 31))))

  (func $finalize64 (param $h64 i64) (param $ptr i32) (param $len i32) (result i64)
        (local $end i32)
        (local.set $end (i32.add (local.get $ptr) (local.get $len)))
        ;; For the remaining words not covered above, either 0, 1, 2 or 3
        (block $exit-remaining-words
               (loop $remaining-words-loop
                     (br_if $exit-remaining-words (i32.gt_u (i32.add (local.get $ptr) (i32.const 8)) (local.get $end)))
                     (local.set $h64 (i64.xor (local.get $h64) (call $round64 (i64.const 0) (i64.load (local.get $ptr)))))
                     (local.set $h64 (i64.add
                                       (i64.mul
                                         (i64.rotl (local.get $h64) (i64.const 27))
                                         (global.get $PRIME64_1))
                                       (global.get $PRIME64_4)))
                     (local.set $ptr (i32.add (local.get $ptr) (i32.const 8)))
                     (br $remaining-words-loop)))
        ;; For the remaining half word. That is when there are more than 32bits
        ;; remaining which didn't make a whole word.
        (if
          (i32.le_u (i32.add (local.get $ptr) (i32.const 4)) (local.get $end))
          (then
            (local.set $h64 (i64.xor (local.get $h64) (i64.mul (i64.load32_u (local.get $ptr)) (global.get $PRIME64_1))))
            (local.set $h64 (i64.add
                              (i64.mul
                                (i64.rotl (local.get $h64) (i64.const 23))
                                (global.get $PRIME64_2))
                              (global.get $PRIME64_3)))
            (local.set $ptr (i32.add (local.get $ptr) (i32.const 4)))))
        ;; For the remaining bytes that didn't make a half a word (32bits),
        ;; either 0, 1, 2 or 3 bytes, as 4bytes = 32bits = 1/2 word.
        (block $exit-remaining-bytes
               (loop $remaining-bytes-loop
                     (br_if $exit-remaining-bytes (i32.ge_u (local.get $ptr) (local.get $end)))
                     (local.set $h64 (i64.xor (local.get $h64) (i64.mul (i64.load8_u (local.get $ptr)) (global.get $PRIME64_5))))
                     (local.set $h64 (i64.mul (i64.rotl (local.get $h64) (i64.const 11)) (global.get $PRIME64_1)))
                     (local.set $ptr (i32.add (local.get $ptr) (i32.const 1)))
                     (br $remaining-bytes-loop)))
        (local.set $h64 (i64.xor (local.get $h64) (i64.shr_u (local.get $h64) (i64.const 33))))
        (local.set $h64 (i64.mul (local.get $h64) (global.get $PRIME64_2)))
        (local.set $h64 (i64.xor (local.get $h64) (i64.shr_u (local.get $h64) (i64.const 29))))
        (local.set $h64 (i64.mul (local.get $h64) (global.get $PRIME64_3)))
        (local.set $h64 (i64.xor (local.get $h64) (i64.shr_u (local.get $h64) (i64.const 32))))
        (local.get $h64))

  (func $round64 (param $acc i64) (param $value i64) (result i64)
        (local.set $acc (i64.add  (local.get $acc) (i64.mul (local.get $value) (global.get $PRIME64_2))))
        (local.set $acc (i64.rotl (local.get $acc) (i64.const 31)))
        (local.set $acc (i64.mul (local.get $acc) (global.get $PRIME64_1)))
        (local.get $acc))

  (func $merge-round64 (param $acc i64) (param $value i64) (result i64)
        (local.set $value (call $round64 (i64.const 0) (local.get $value)))
        (local.set $acc (i64.xor (local.get $acc) (local.get $value)))
        (local.set $acc (i64.add (i64.mul (local.get $acc) (global.get $PRIME64_1)) (global.get $PRIME64_4)))
        (local.get $acc))

  ;; Initialize an XXH64 State Struct
  (func (export "init64") (param $statePtr i32) (param $seed i64)
        (i64.store 
          (i32.add (local.get $statePtr) (global.get $SO_64_V1))
          (i64.add (i64.add (local.get $seed) (global.get $PRIME64_1)) (global.get $PRIME64_2)))
        (i64.store 
          (i32.add (local.get $statePtr) (global.get $SO_64_V2))
          (i64.add (local.get $seed) (global.get $PRIME64_2)))
        (i64.store
          (i32.add (local.get $statePtr) (global.get $SO_64_V3))
          (local.get $seed))
        (i64.store 
          (i32.add (local.get $statePtr) (global.get $SO_64_V4))
          (i64.sub (local.get $seed) (global.get $PRIME64_1))))

  ;; Update an XXH64 State Struct with an array of input bytes
  (func (export "update64") (param $statePtr i32) (param $inputPtr i32) (param $len i32)
        (local $end i32)
        (local $limit i32)
        (local $mem64Ptr i32)
        (local $initial-memsize i32)
        (local $v1 i64)
        (local $v2 i64)
        (local $v3 i64)
        (local $v4 i64)
        (local.set $end (i32.add (local.get $inputPtr) (local.get $len)))
        (local.set $mem64Ptr (i32.add (local.get $statePtr) (global.get $SO_64_MEM64)))
        (local.set $initial-memsize (i32.load (i32.add (local.get $statePtr) (global.get $SO_64_MEMSIZE))))
        (i64.store (i32.add (local.get $statePtr) (global.get $SO_64_TOTAL_LEN))
          (i64.add 
            (i64.load (i32.add (local.get $statePtr) (global.get $SO_64_TOTAL_LEN)))
            (i64.extend_i32_u (local.get $len))))
        (if (i32.lt_u
          (i32.add (local.get $len) (local.get $initial-memsize))
          (i32.const 32))
          (then
            (memory.copy
              (i32.add (local.get $mem64Ptr) (local.get $initial-memsize))
              (local.get $inputPtr)
              (local.get $len))
            (i32.store 
              (i32.add (local.get $statePtr) (global.get $SO_64_MEMSIZE))
              (i32.add (local.get $initial-memsize) (local.get $len)))
            (return)))
        (if (i32.ne (local.get $initial-memsize) (i32.const 0))
          (then
            (memory.copy
              (i32.add (local.get $mem64Ptr) (local.get $initial-memsize))
              (local.get $inputPtr)
              (i32.sub (i32.const 32) (local.get $initial-memsize)))
            (i64.store 
              (i32.add (local.get $statePtr) (global.get $SO_64_V1))
              (call $round64 
                (i64.load (i32.add (local.get $statePtr) (global.get $SO_64_V1)))
                (i64.load (local.get $mem64Ptr))))
            (i64.store 
              (i32.add (local.get $statePtr) (global.get $SO_64_V2))
              (call $round64 
                (i64.load (i32.add (local.get $statePtr) (global.get $SO_64_V2)))
                (i64.load (i32.add (local.get $mem64Ptr) (i32.const 8)))))
            (i64.store 
              (i32.add (local.get $statePtr) (global.get $SO_64_V3))
              (call $round64 
                (i64.load (i32.add (local.get $statePtr) (global.get $SO_64_V3)))
                (i64.load (i32.add (local.get $mem64Ptr) (i32.const 16)))))
            (i64.store 
              (i32.add (local.get $statePtr) (global.get $SO_64_V4))
              (call $round64 
                (i64.load (i32.add (local.get $statePtr) (global.get $SO_64_V4)))
                (i64.load (i32.add (local.get $mem64Ptr) (i32.const 24)))))
            (local.set $inputPtr (i32.add (local.get $inputPtr) (i32.sub (i32.const 32) (local.get $initial-memsize))))
            (i32.store (i32.add (local.get $statePtr) (global.get $SO_64_MEMSIZE)) (i32.const 0))))
        (if (i32.le_u (i32.add (local.get $inputPtr) (i32.const 32)) (local.get $end))
          (then
            (local.set $limit (i32.sub (local.get $end) (i32.const 32)))
            (local.set $v1 (i64.load (i32.add (local.get $statePtr) (global.get $SO_64_V1))))
            (local.set $v2 (i64.load (i32.add (local.get $statePtr) (global.get $SO_64_V2))))
            (local.set $v3 (i64.load (i32.add (local.get $statePtr) (global.get $SO_64_V3))))
            (local.set $v4 (i64.load (i32.add (local.get $statePtr) (global.get $SO_64_V4))))
            (loop $update-loop
              (local.set $v1 (call $round64 (local.get $v1) (i64.load (local.get $inputPtr))))
              (local.set $inputPtr (i32.add (local.get $inputPtr) (i32.const 8)))
              (local.set $v2 (call $round64 (local.get $v2) (i64.load (local.get $inputPtr))))
              (local.set $inputPtr (i32.add (local.get $inputPtr) (i32.const 8)))
              (local.set $v3 (call $round64 (local.get $v3) (i64.load (local.get $inputPtr))))
              (local.set $inputPtr (i32.add (local.get $inputPtr) (i32.const 8)))
              (local.set $v4 (call $round64 (local.get $v4) (i64.load (local.get $inputPtr))))
              (local.set $inputPtr (i32.add (local.get $inputPtr) (i32.const 8)))
              (br_if $update-loop (i32.le_u (local.get $inputPtr) (local.get $limit))))
            (i64.store (i32.add (local.get $statePtr) (global.get $SO_64_V1)) (local.get $v1))
            (i64.store (i32.add (local.get $statePtr) (global.get $SO_64_V2)) (local.get $v2))
            (i64.store (i32.add (local.get $statePtr) (global.get $SO_64_V3)) (local.get $v3))
            (i64.store (i32.add (local.get $statePtr) (global.get $SO_64_V4)) (local.get $v4))))
        (if (i32.lt_u (local.get $inputPtr) (local.get $end))
          (then
            (memory.copy
              (local.get $mem64Ptr)
              (local.get $inputPtr)
              (i32.sub (local.get $end) (local.get $inputPtr)))
            (i32.store 
              (i32.add (local.get $statePtr) (global.get $SO_64_MEMSIZE))
              (i32.sub (local.get $end) (local.get $inputPtr))))))

  ;; Digest an XXH64 State struct into a hash value
  (func (export "digest64") (param $ptr i32) (result i64)
        (local $h64 i64)
        (local $v1 i64)
        (local $v2 i64)
        (local $v3 i64)
        (local $v4 i64)
        (local $total_len i64)
        (local.set $total_len (i64.load (i32.add (local.get $ptr) (global.get $SO_64_TOTAL_LEN))))
        (local.set $v3 (i64.load (i32.add (local.get $ptr) (global.get $SO_64_V3))))
        (if (i64.ge_u (local.get $total_len) (i64.const 32))
          (then
            (local.set $v1 (i64.load (i32.add (local.get $ptr) (global.get $SO_64_V1))))
            (local.set $v2 (i64.load (i32.add (local.get $ptr) (global.get $SO_64_V2))))
            (local.set $v4 (i64.load (i32.add (local.get $ptr) (global.get $SO_64_V4))))
            (local.set $h64 (i64.add
                              (i64.add 
                                (i64.rotl (local.get $v1) (i64.const 1))
                                (i64.rotl (local.get $v2) (i64.const 7)))
                              (i64.add
                                (i64.rotl (local.get $v3) (i64.const 12))
                                (i64.rotl (local.get $v4) (i64.const 18)))))
            (local.set $h64 (call $merge-round64 (local.get $h64) (local.get $v1)))
            (local.set $h64 (call $merge-round64 (local.get $h64) (local.get $v2)))
            (local.set $h64 (call $merge-round64 (local.get $h64) (local.get $v3)))
            (local.set $h64 (call $merge-round64 (local.get $h64) (local.get $v4))))
          (else (local.set $h64 (i64.add (local.get $v3) (global.get $PRIME64_5)))))
        (local.set $h64 (i64.add (local.get $h64) (local.get $total_len)))
        (call $finalize64 
          (local.get $h64)
          (i32.add (local.get $ptr) (global.get $SO_64_MEM64))
          (i32.wrap_i64 (i64.and (local.get $total_len) (i64.const 31)))))

  ;; ==========================================================================
  ;; XXH3, 128-bit variant (XXH128)
  ;;
  ;; Ported from the reference implementation in xxhash.h. The secret is always
  ;; XXH_SECRET_DEFAULT_SIZE (192) bytes long, which turns a few of the
  ;; reference implementation's derived quantities into constants:
  ;;   nbStripesPerBlock = (192 - 64) / 8 = 16
  ;;   block_len         = 64 * 16        = 1024
  ;;   secretLimit       = 192 - 64       = 128
  ;; ==========================================================================

  ;; The high 64 bits of the unsigned 64x64->128 bit product. Wasm has no
  ;; widening multiply, so it's assembled from four 32x32 products. The low 64
  ;; bits are plain i64.mul, which callers compute themselves.
  (func $mul64to128-high (param $a i64) (param $b i64) (result i64)
        (local $aLo i64)
        (local $aHi i64)
        (local $bLo i64)
        (local $bHi i64)
        (local $loLo i64)
        (local $hiLo i64)
        (local $cross i64)
        (local.set $aLo (i64.and (local.get $a) (i64.const 0xFFFFFFFF)))
        (local.set $aHi (i64.shr_u (local.get $a) (i64.const 32)))
        (local.set $bLo (i64.and (local.get $b) (i64.const 0xFFFFFFFF)))
        (local.set $bHi (i64.shr_u (local.get $b) (i64.const 32)))
        (local.set $loLo (i64.mul (local.get $aLo) (local.get $bLo)))
        (local.set $hiLo (i64.mul (local.get $aHi) (local.get $bLo)))
        (local.set $cross
          (i64.add
            (i64.add
              (i64.shr_u (local.get $loLo) (i64.const 32))
              (i64.and (local.get $hiLo) (i64.const 0xFFFFFFFF)))
            (i64.mul (local.get $aLo) (local.get $bHi))))
        (i64.add
          (i64.add
            (i64.shr_u (local.get $hiLo) (i64.const 32))
            (i64.shr_u (local.get $cross) (i64.const 32)))
          (i64.mul (local.get $aHi) (local.get $bHi))))

  ;; XXH3_mul128_fold64: both halves of the 128-bit product, xored together
  (func $mul128-fold64 (param $a i64) (param $b i64) (result i64)
        (i64.xor
          (i64.mul (local.get $a) (local.get $b))
          (call $mul64to128-high (local.get $a) (local.get $b))))

  (func $swap32 (param $v i32) (result i32)
        (i32.or
          (i32.or
            (i32.shl (local.get $v) (i32.const 24))
            (i32.and (i32.shl (local.get $v) (i32.const 8)) (i32.const 0x00FF0000)))
          (i32.or
            (i32.and (i32.shr_u (local.get $v) (i32.const 8)) (i32.const 0x0000FF00))
            (i32.shr_u (local.get $v) (i32.const 24)))))

  (func $swap64 (param $v i64) (result i64)
        (i64.or
          (i64.or
            (i64.or
              (i64.shl (local.get $v) (i64.const 56))
              (i64.and (i64.shl (local.get $v) (i64.const 40)) (i64.const 0x00FF000000000000)))
            (i64.or
              (i64.and (i64.shl (local.get $v) (i64.const 24)) (i64.const 0x0000FF0000000000))
              (i64.and (i64.shl (local.get $v) (i64.const 8))  (i64.const 0x000000FF00000000))))
          (i64.or
            (i64.or
              (i64.and (i64.shr_u (local.get $v) (i64.const 8))  (i64.const 0x00000000FF000000))
              (i64.and (i64.shr_u (local.get $v) (i64.const 24)) (i64.const 0x0000000000FF0000)))
            (i64.or
              (i64.and (i64.shr_u (local.get $v) (i64.const 40)) (i64.const 0x000000000000FF00))
              (i64.shr_u (local.get $v) (i64.const 56))))))

  ;; XXH64_avalanche
  (func $avalanche64 (param $h i64) (result i64)
        (local.set $h (i64.xor (local.get $h) (i64.shr_u (local.get $h) (i64.const 33))))
        (local.set $h (i64.mul (local.get $h) (global.get $PRIME64_2)))
        (local.set $h (i64.xor (local.get $h) (i64.shr_u (local.get $h) (i64.const 29))))
        (local.set $h (i64.mul (local.get $h) (global.get $PRIME64_3)))
        (i64.xor (local.get $h) (i64.shr_u (local.get $h) (i64.const 32))))

  ;; XXH3_avalanche
  (func $avalanche3 (param $h i64) (result i64)
        (local.set $h (i64.xor (local.get $h) (i64.shr_u (local.get $h) (i64.const 37))))
        (local.set $h (i64.mul (local.get $h) (global.get $PRIME_MX1)))
        (i64.xor (local.get $h) (i64.shr_u (local.get $h) (i64.const 32))))

  ;; XXH3_len_1to3_128b
  (func $xxh3-128-len-1to3 (param $ptr i32) (param $len i32) (param $seed i64) (param $out i32)
        (local $combinedl i32)
        (local.set $combinedl
          (i32.or
            (i32.or
              (i32.shl (i32.load8_u (local.get $ptr)) (i32.const 16))
              (i32.shl
                (i32.load8_u (i32.add (local.get $ptr) (i32.shr_u (local.get $len) (i32.const 1))))
                (i32.const 24)))
            (i32.or
              (i32.load8_u (i32.sub (i32.add (local.get $ptr) (local.get $len)) (i32.const 1)))
              (i32.shl (local.get $len) (i32.const 8)))))
        (i64.store (local.get $out)
          (call $avalanche64
            (i64.xor
              (i64.extend_i32_u (local.get $combinedl))
              (i64.add
                (i64.extend_i32_u
                  (i32.xor
                    (i32.load (global.get $SECRET))
                    (i32.load offset=4 (global.get $SECRET))))
                (local.get $seed)))))
        (i64.store offset=8 (local.get $out)
          (call $avalanche64
            (i64.xor
              (i64.extend_i32_u (i32.rotl (call $swap32 (local.get $combinedl)) (i32.const 13)))
              (i64.sub
                (i64.extend_i32_u
                  (i32.xor
                    (i32.load offset=8 (global.get $SECRET))
                    (i32.load offset=12 (global.get $SECRET))))
                (local.get $seed))))))

  ;; XXH3_len_4to8_128b
  (func $xxh3-128-len-4to8 (param $ptr i32) (param $len i32) (param $seed i64) (param $out i32)
        (local $keyed i64)
        (local $lo i64)
        (local $hi i64)
        (local.set $seed
          (i64.xor
            (local.get $seed)
            (i64.shl
              (i64.extend_i32_u (call $swap32 (i32.wrap_i64 (local.get $seed))))
              (i64.const 32))))
        (local.set $keyed
          (i64.xor
            (i64.add
              (i64.load32_u (local.get $ptr))
              (i64.shl
                (i64.load32_u (i32.sub (i32.add (local.get $ptr) (local.get $len)) (i32.const 4)))
                (i64.const 32)))
            (i64.add
              (i64.xor
                (i64.load offset=16 (global.get $SECRET))
                (i64.load offset=24 (global.get $SECRET)))
              (local.get $seed))))
        ;; Shifting the length left keeps the multiplier odd
        (local.set $hi
          (i64.add
            (global.get $PRIME64_1)
            (i64.shl (i64.extend_i32_u (local.get $len)) (i64.const 2))))
        (local.set $lo (i64.mul (local.get $keyed) (local.get $hi)))
        (local.set $hi (call $mul64to128-high (local.get $keyed) (local.get $hi)))
        (local.set $hi (i64.add (local.get $hi) (i64.shl (local.get $lo) (i64.const 1))))
        (local.set $lo (i64.xor (local.get $lo) (i64.shr_u (local.get $hi) (i64.const 3))))
        (local.set $lo (i64.xor (local.get $lo) (i64.shr_u (local.get $lo) (i64.const 35))))
        (local.set $lo (i64.mul (local.get $lo) (global.get $PRIME_MX2)))
        (i64.store (local.get $out)
          (i64.xor (local.get $lo) (i64.shr_u (local.get $lo) (i64.const 28))))
        (i64.store offset=8 (local.get $out) (call $avalanche3 (local.get $hi))))

  ;; XXH3_len_9to16_128b
  (func $xxh3-128-len-9to16 (param $ptr i32) (param $len i32) (param $seed i64) (param $out i32)
        (local $inputHi i64)
        (local $keyed i64)
        (local $mLo i64)
        (local $mHi i64)
        (local.set $inputHi
          (i64.load (i32.sub (i32.add (local.get $ptr) (local.get $len)) (i32.const 8))))
        (local.set $keyed
          (i64.xor
            (i64.xor (i64.load (local.get $ptr)) (local.get $inputHi))
            (i64.sub
              (i64.xor
                (i64.load offset=32 (global.get $SECRET))
                (i64.load offset=40 (global.get $SECRET)))
              (local.get $seed))))
        (local.set $mLo (i64.mul (local.get $keyed) (global.get $PRIME64_1)))
        (local.set $mHi (call $mul64to128-high (local.get $keyed) (global.get $PRIME64_1)))
        ;; Put the length in the middle of m128, so it mixes into both halves of
        ;; the 128x64 multiply below.
        (local.set $mLo
          (i64.add
            (local.get $mLo)
            (i64.shl
              (i64.extend_i32_u (i32.sub (local.get $len) (i32.const 1)))
              (i64.const 54))))
        (local.set $inputHi
          (i64.xor
            (local.get $inputHi)
            (i64.add
              (i64.xor
                (i64.load offset=48 (global.get $SECRET))
                (i64.load offset=56 (global.get $SECRET)))
              (local.get $seed))))
        (local.set $mHi
          (i64.add
            (local.get $mHi)
            (i64.add
              (local.get $inputHi)
              (i64.mul
                (i64.extend_i32_u (i32.wrap_i64 (local.get $inputHi)))
                (i64.extend_i32_u (i32.sub (global.get $PRIME32_2) (i32.const 1)))))))
        (local.set $mLo (i64.xor (local.get $mLo) (call $swap64 (local.get $mHi))))
        ;; 128x64 multiply: h128 = m128 * PRIME64_2
        (i64.store (local.get $out)
          (call $avalanche3 (i64.mul (local.get $mLo) (global.get $PRIME64_2))))
        (i64.store offset=8 (local.get $out)
          (call $avalanche3
            (i64.add
              (call $mul64to128-high (local.get $mLo) (global.get $PRIME64_2))
              (i64.mul (local.get $mHi) (global.get $PRIME64_2))))))

  ;; XXH3_len_0to16_128b
  (func $xxh3-128-len-0to16 (param $ptr i32) (param $len i32) (param $seed i64) (param $out i32)
        (if (i32.gt_u (local.get $len) (i32.const 8))
          (then
            (call $xxh3-128-len-9to16
              (local.get $ptr) (local.get $len) (local.get $seed) (local.get $out))
            (return)))
        (if (i32.ge_u (local.get $len) (i32.const 4))
          (then
            (call $xxh3-128-len-4to8
              (local.get $ptr) (local.get $len) (local.get $seed) (local.get $out))
            (return)))
        (if (local.get $len)
          (then
            (call $xxh3-128-len-1to3
              (local.get $ptr) (local.get $len) (local.get $seed) (local.get $out))
            (return)))
        (i64.store (local.get $out)
          (call $avalanche64
            (i64.xor
              (local.get $seed)
              (i64.xor
                (i64.load offset=64 (global.get $SECRET))
                (i64.load offset=72 (global.get $SECRET))))))
        (i64.store offset=8 (local.get $out)
          (call $avalanche64
            (i64.xor
              (local.get $seed)
              (i64.xor
                (i64.load offset=80 (global.get $SECRET))
                (i64.load offset=88 (global.get $SECRET)))))))

  ;; XXH3_mix16B
  (func $mix16B (param $inputPtr i32) (param $secretPtr i32) (param $seed i64) (result i64)
        (call $mul128-fold64
          (i64.xor
            (i64.load (local.get $inputPtr))
            (i64.add (i64.load (local.get $secretPtr)) (local.get $seed)))
          (i64.xor
            (i64.load offset=8 (local.get $inputPtr))
            (i64.sub (i64.load offset=8 (local.get $secretPtr)) (local.get $seed)))))

  ;; XXH128_mix32B, folding into the $accLo and $accHi globals
  (func $mix32B (param $in1 i32) (param $in2 i32) (param $secretPtr i32) (param $seed i64)
        (global.set $accLo
          (i64.add
            (global.get $accLo)
            (call $mix16B (local.get $in1) (local.get $secretPtr) (local.get $seed))))
        (global.set $accLo
          (i64.xor
            (global.get $accLo)
            (i64.add (i64.load (local.get $in2)) (i64.load offset=8 (local.get $in2)))))
        (global.set $accHi
          (i64.add
            (global.get $accHi)
            (call $mix16B
              (local.get $in2)
              (i32.add (local.get $secretPtr) (i32.const 16))
              (local.get $seed))))
        (global.set $accHi
          (i64.xor
            (global.get $accHi)
            (i64.add (i64.load (local.get $in1)) (i64.load offset=8 (local.get $in1))))))

  ;; Shared tail of the 17..128 and 129..240 byte paths
  (func $xxh3-128-mid-final (param $len i32) (param $seed i64) (param $out i32)
        (i64.store (local.get $out)
          (call $avalanche3 (i64.add (global.get $accLo) (global.get $accHi))))
        (i64.store offset=8 (local.get $out)
          (i64.sub
            (i64.const 0)
            (call $avalanche3
              (i64.add
                (i64.add
                  (i64.mul (global.get $accLo) (global.get $PRIME64_1))
                  (i64.mul (global.get $accHi) (global.get $PRIME64_4)))
                (i64.mul
                  (i64.sub (i64.extend_i32_u (local.get $len)) (local.get $seed))
                  (global.get $PRIME64_2)))))))

  ;; XXH3_len_17to128_128b
  (func $xxh3-128-len-17to128 (param $ptr i32) (param $len i32) (param $seed i64) (param $out i32)
        (local $end i32)
        (local.set $end (i32.add (local.get $ptr) (local.get $len)))
        (global.set $accLo (i64.mul (i64.extend_i32_u (local.get $len)) (global.get $PRIME64_1)))
        (global.set $accHi (i64.const 0))
        (if (i32.gt_u (local.get $len) (i32.const 32))
          (then
            (if (i32.gt_u (local.get $len) (i32.const 64))
              (then
                (if (i32.gt_u (local.get $len) (i32.const 96))
                  (then
                    (call $mix32B
                      (i32.add (local.get $ptr) (i32.const 48))
                      (i32.sub (local.get $end) (i32.const 64))
                      (i32.add (global.get $SECRET) (i32.const 96))
                      (local.get $seed))))
                (call $mix32B
                  (i32.add (local.get $ptr) (i32.const 32))
                  (i32.sub (local.get $end) (i32.const 48))
                  (i32.add (global.get $SECRET) (i32.const 64))
                  (local.get $seed))))
            (call $mix32B
              (i32.add (local.get $ptr) (i32.const 16))
              (i32.sub (local.get $end) (i32.const 32))
              (i32.add (global.get $SECRET) (i32.const 32))
              (local.get $seed))))
        (call $mix32B
          (local.get $ptr)
          (i32.sub (local.get $end) (i32.const 16))
          (global.get $SECRET)
          (local.get $seed))
        (call $xxh3-128-mid-final (local.get $len) (local.get $seed) (local.get $out)))

  ;; XXH3_len_129to240_128b
  (func $xxh3-128-len-129to240 (param $ptr i32) (param $len i32) (param $seed i64) (param $out i32)
        (local $i i32)
        (local $end i32)
        (local.set $end (i32.add (local.get $ptr) (local.get $len)))
        (global.set $accLo (i64.mul (i64.extend_i32_u (local.get $len)) (global.get $PRIME64_1)))
        (global.set $accHi (i64.const 0))
        ;; The offsets are tracked as offset + 32, so that the unmodified length
        ;; can be used as the upper bound of the second loop.
        (local.set $i (i32.const 32))
        (loop $first-128-bytes
          (call $mix32B
            (i32.sub (i32.add (local.get $ptr) (local.get $i)) (i32.const 32))
            (i32.sub (i32.add (local.get $ptr) (local.get $i)) (i32.const 16))
            (i32.sub (i32.add (global.get $SECRET) (local.get $i)) (i32.const 32))
            (local.get $seed))
          (local.set $i (i32.add (local.get $i) (i32.const 32)))
          (br_if $first-128-bytes (i32.lt_u (local.get $i) (i32.const 160))))
        (global.set $accLo (call $avalanche3 (global.get $accLo)))
        (global.set $accHi (call $avalanche3 (global.get $accHi)))
        ;; `i <= len` duplicates the last 32 bytes when len is a multiple of 32.
        ;; That's needed to keep the hash values stable.
        (block $exit-remaining-bytes
          (loop $remaining-bytes
            (br_if $exit-remaining-bytes (i32.gt_u (local.get $i) (local.get $len)))
            (call $mix32B
              (i32.sub (i32.add (local.get $ptr) (local.get $i)) (i32.const 32))
              (i32.sub (i32.add (local.get $ptr) (local.get $i)) (i32.const 16))
              ;; secret + XXH3_MIDSIZE_STARTOFFSET + i - 160
              (i32.sub (i32.add (global.get $SECRET) (local.get $i)) (i32.const 157))
              (local.get $seed))
            (local.set $i (i32.add (local.get $i) (i32.const 32)))
            (br $remaining-bytes)))
        ;; Last bytes, with the secret taken from
        ;; XXH3_SECRET_SIZE_MIN - XXH3_MIDSIZE_LASTOFFSET - 16 = 136 - 17 - 16
        (call $mix32B
          (i32.sub (local.get $end) (i32.const 16))
          (i32.sub (local.get $end) (i32.const 32))
          (i32.add (global.get $SECRET) (i32.const 103))
          (i64.sub (i64.const 0) (local.get $seed)))
        (call $xxh3-128-mid-final (local.get $len) (local.get $seed) (local.get $out)))

  ;; XXH3_accumulate_512_scalar, one 64 byte stripe over the 8 accumulator lanes
  (func $accumulate-512 (param $accPtr i32) (param $inputPtr i32) (param $secretPtr i32)
        (local $lane i32)
        (local $lanePtr i32)
        (local $swapPtr i32)
        (local $dataVal i64)
        (local $dataKey i64)
        (loop $lanes
          (local.set $dataVal
            (i64.load (i32.add (local.get $inputPtr) (i32.shl (local.get $lane) (i32.const 3)))))
          (local.set $dataKey
            (i64.xor
              (local.get $dataVal)
              (i64.load (i32.add (local.get $secretPtr) (i32.shl (local.get $lane) (i32.const 3))))))
          ;; acc[lane ^ 1] += data_val, swapping adjacent lanes
          (local.set $swapPtr
            (i32.add
              (local.get $accPtr)
              (i32.shl (i32.xor (local.get $lane) (i32.const 1)) (i32.const 3))))
          (i64.store (local.get $swapPtr)
            (i64.add (i64.load (local.get $swapPtr)) (local.get $dataVal)))
          (local.set $lanePtr
            (i32.add (local.get $accPtr) (i32.shl (local.get $lane) (i32.const 3))))
          (i64.store (local.get $lanePtr)
            (i64.add
              (i64.load (local.get $lanePtr))
              (i64.mul
                (i64.and (local.get $dataKey) (i64.const 0xFFFFFFFF))
                (i64.shr_u (local.get $dataKey) (i64.const 32)))))
          (local.set $lane (i32.add (local.get $lane) (i32.const 1)))
          (br_if $lanes (i32.lt_u (local.get $lane) (i32.const 8)))))

  ;; XXH3_scrambleAcc_scalar
  (func $scramble-acc (param $accPtr i32) (param $secretPtr i32)
        (local $lane i32)
        (local $lanePtr i32)
        (local $acc64 i64)
        (loop $lanes
          (local.set $lanePtr
            (i32.add (local.get $accPtr) (i32.shl (local.get $lane) (i32.const 3))))
          (local.set $acc64 (i64.load (local.get $lanePtr)))
          (local.set $acc64
            (i64.xor (local.get $acc64) (i64.shr_u (local.get $acc64) (i64.const 47))))
          (local.set $acc64
            (i64.xor
              (local.get $acc64)
              (i64.load (i32.add (local.get $secretPtr) (i32.shl (local.get $lane) (i32.const 3))))))
          (i64.store (local.get $lanePtr)
            (i64.mul (local.get $acc64) (i64.extend_i32_u (global.get $PRIME32_1))))
          (local.set $lane (i32.add (local.get $lane) (i32.const 1)))
          (br_if $lanes (i32.lt_u (local.get $lane) (i32.const 8)))))

  ;; XXH3_accumulate, $nbStripes consecutive stripes
  (func $accumulate
        (param $accPtr i32) (param $inputPtr i32) (param $secretPtr i32) (param $nbStripes i32)
        (local $n i32)
        (block $exit-stripes
          (loop $stripes
            (br_if $exit-stripes (i32.ge_u (local.get $n) (local.get $nbStripes)))
            (call $accumulate-512
              (local.get $accPtr)
              (i32.add (local.get $inputPtr) (i32.shl (local.get $n) (i32.const 6)))
              (i32.add (local.get $secretPtr) (i32.shl (local.get $n) (i32.const 3))))
            (local.set $n (i32.add (local.get $n) (i32.const 1)))
            (br $stripes))))

  ;; XXH3_INIT_ACC
  (func $init-acc (param $accPtr i32)
        (i64.store          (local.get $accPtr) (i64.extend_i32_u (global.get $PRIME32_3)))
        (i64.store offset=8  (local.get $accPtr) (global.get $PRIME64_1))
        (i64.store offset=16 (local.get $accPtr) (global.get $PRIME64_2))
        (i64.store offset=24 (local.get $accPtr) (global.get $PRIME64_3))
        (i64.store offset=32 (local.get $accPtr) (global.get $PRIME64_4))
        (i64.store offset=40 (local.get $accPtr) (i64.extend_i32_u (global.get $PRIME32_2)))
        (i64.store offset=48 (local.get $accPtr) (global.get $PRIME64_5))
        (i64.store offset=56 (local.get $accPtr) (i64.extend_i32_u (global.get $PRIME32_1))))

  ;; XXH3_mergeAccs, converging the 8 lanes into a single 64-bit value
  (func $merge-accs (param $accPtr i32) (param $secretPtr i32) (param $start i64) (result i64)
        (local $i i32)
        (local $result i64)
        (local $accPairPtr i32)
        (local $secretPairPtr i32)
        (local.set $result (local.get $start))
        (loop $pairs
          (local.set $accPairPtr
            (i32.add (local.get $accPtr) (i32.shl (local.get $i) (i32.const 4))))
          (local.set $secretPairPtr
            (i32.add (local.get $secretPtr) (i32.shl (local.get $i) (i32.const 4))))
          (local.set $result
            (i64.add
              (local.get $result)
              (call $mul128-fold64
                (i64.xor
                  (i64.load (local.get $accPairPtr))
                  (i64.load (local.get $secretPairPtr)))
                (i64.xor
                  (i64.load offset=8 (local.get $accPairPtr))
                  (i64.load offset=8 (local.get $secretPairPtr))))))
          (local.set $i (i32.add (local.get $i) (i32.const 1)))
          (br_if $pairs (i32.lt_u (local.get $i) (i32.const 4))))
        (call $avalanche3 (local.get $result)))

  ;; XXH3_initCustomSecret_scalar, deriving a secret from a seed
  (func $init-custom-secret (param $dst i32) (param $seed i64)
        (local $i i32)
        (loop $rounds
          (i64.store
            (i32.add (local.get $dst) (local.get $i))
            (i64.add
              (i64.load (i32.add (global.get $SECRET) (local.get $i)))
              (local.get $seed)))
          (i64.store offset=8
            (i32.add (local.get $dst) (local.get $i))
            (i64.sub
              (i64.load offset=8 (i32.add (global.get $SECRET) (local.get $i)))
              (local.get $seed)))
          (local.set $i (i32.add (local.get $i) (i32.const 16)))
          (br_if $rounds (i32.lt_u (local.get $i) (i32.const 192)))))

  ;; XXH3_finalizeLong_128b. The two merges read the secret at offsets that are
  ;; deliberately not multiples of 8, so they differ from the accumulator.
  (func $xxh3-128-finalize-long
        (param $accPtr i32) (param $secretPtr i32) (param $len i64) (param $out i32)
        (i64.store (local.get $out)
          (call $merge-accs
            (local.get $accPtr)
            (i32.add (local.get $secretPtr) (i32.const 11))
            (i64.mul (local.get $len) (global.get $PRIME64_1))))
        (i64.store offset=8 (local.get $out)
          (call $merge-accs
            (local.get $accPtr)
            ;; secretSize - XXH_STRIPE_LEN - XXH_SECRET_MERGEACCS_START
            (i32.add (local.get $secretPtr) (i32.const 117))
            (i64.xor (i64.mul (local.get $len) (global.get $PRIME64_2)) (i64.const -1)))))

  ;; XXH3_hashLong_128b_internal, for inputs longer than 240 bytes
  (func $xxh3-128-long (param $ptr i32) (param $len i32) (param $secretPtr i32) (param $out i32)
        (local $nbBlocks i32)
        (local $n i32)
        (call $init-acc (global.get $ACC))
        (local.set $nbBlocks (i32.div_u (i32.sub (local.get $len) (i32.const 1)) (i32.const 1024)))
        (block $exit-blocks
          (loop $blocks
            (br_if $exit-blocks (i32.ge_u (local.get $n) (local.get $nbBlocks)))
            (call $accumulate
              (global.get $ACC)
              (i32.add (local.get $ptr) (i32.shl (local.get $n) (i32.const 10)))
              (local.get $secretPtr)
              (i32.const 16))
            (call $scramble-acc (global.get $ACC) (i32.add (local.get $secretPtr) (i32.const 128)))
            (local.set $n (i32.add (local.get $n) (i32.const 1)))
            (br $blocks)))
        ;; Last partial block
        (call $accumulate
          (global.get $ACC)
          (i32.add (local.get $ptr) (i32.shl (local.get $nbBlocks) (i32.const 10)))
          (local.get $secretPtr)
          (i32.div_u
            (i32.sub
              (i32.sub (local.get $len) (i32.const 1))
              (i32.shl (local.get $nbBlocks) (i32.const 10)))
            (i32.const 64)))
        ;; Last stripe, which may overlap the partial block just consumed
        (call $accumulate-512
          (global.get $ACC)
          (i32.sub (i32.add (local.get $ptr) (local.get $len)) (i32.const 64))
          ;; secretSize - XXH_STRIPE_LEN - XXH_SECRET_LASTACC_START
          (i32.add (local.get $secretPtr) (i32.const 121)))
        (call $xxh3-128-finalize-long
          (global.get $ACC)
          (local.get $secretPtr)
          (i64.extend_i32_u (local.get $len))
          (local.get $out)))

  ;; This is the actual WebAssembly implementation for one-shot XXH3-128.
  ;; $ptr indicates the beginning of the memory where the to-be-hashed data is
  ;; stored, $len is the length of the data and $seed is the seed to be used in
  ;; the hash invocation. The 128-bit result doesn't fit in a return value, so
  ;; it's written to memory instead: the low 64 bits at $out and the high 64
  ;; bits at $out + 8.
  (func $xxh3-128 (export "xxh3_128")
        (param $ptr i32) (param $len i32) (param $seed i64) (param $out i32)
        (if (i32.le_u (local.get $len) (i32.const 16))
          (then
            (call $xxh3-128-len-0to16
              (local.get $ptr) (local.get $len) (local.get $seed) (local.get $out))
            (return)))
        (if (i32.le_u (local.get $len) (i32.const 128))
          (then
            (call $xxh3-128-len-17to128
              (local.get $ptr) (local.get $len) (local.get $seed) (local.get $out))
            (return)))
        (if (i32.le_u (local.get $len) (i32.const 240))
          (then
            (call $xxh3-128-len-129to240
              (local.get $ptr) (local.get $len) (local.get $seed) (local.get $out))
            (return)))
        ;; Long inputs consume the secret itself, so a seed has to be baked into
        ;; a derived one. Deriving from a zero seed is the identity, so the
        ;; default secret is used directly in that case.
        (if (i64.eqz (local.get $seed))
          (then
            (call $xxh3-128-long
              (local.get $ptr) (local.get $len) (global.get $SECRET) (local.get $out)))
          (else
            (call $init-custom-secret (global.get $CUSTOM_SECRET) (local.get $seed))
            (call $xxh3-128-long
              (local.get $ptr) (local.get $len) (global.get $CUSTOM_SECRET) (local.get $out)))))

  ;; XXH3_consumeStripes. Reads and updates nbStripesSoFar through $soFarPtr and
  ;; returns the input pointer moved past the stripes that were consumed.
  (func $consume-stripes
        (param $accPtr i32) (param $soFarPtr i32) (param $inputPtr i32)
        (param $nbStripes i32) (param $secretPtr i32) (result i32)
        (local $initialSecret i32)
        (local $thisIter i32)
        (local.set $initialSecret
          (i32.add
            (local.get $secretPtr)
            (i32.shl (i32.load (local.get $soFarPtr)) (i32.const 3))))
        ;; Whole blocks, each followed by a scramble
        (if (i32.ge_u
              (local.get $nbStripes)
              (i32.sub (i32.const 16) (i32.load (local.get $soFarPtr))))
          (then
            (local.set $thisIter (i32.sub (i32.const 16) (i32.load (local.get $soFarPtr))))
            (loop $blocks
              (call $accumulate
                (local.get $accPtr)
                (local.get $inputPtr)
                (local.get $initialSecret)
                (local.get $thisIter))
              (call $scramble-acc
                (local.get $accPtr)
                (i32.add (local.get $secretPtr) (i32.const 128)))
              (local.set $inputPtr
                (i32.add (local.get $inputPtr) (i32.shl (local.get $thisIter) (i32.const 6))))
              (local.set $nbStripes (i32.sub (local.get $nbStripes) (local.get $thisIter)))
              ;; Every iteration after the first consumes a whole block
              (local.set $thisIter (i32.const 16))
              (local.set $initialSecret (local.get $secretPtr))
              (br_if $blocks (i32.ge_u (local.get $nbStripes) (i32.const 16))))
            (i32.store (local.get $soFarPtr) (i32.const 0))))
        ;; Trailing partial block
        (if (local.get $nbStripes)
          (then
            (call $accumulate
              (local.get $accPtr)
              (local.get $inputPtr)
              (local.get $initialSecret)
              (local.get $nbStripes))
            (local.set $inputPtr
              (i32.add (local.get $inputPtr) (i32.shl (local.get $nbStripes) (i32.const 6))))
            (i32.store (local.get $soFarPtr)
              (i32.add (i32.load (local.get $soFarPtr)) (local.get $nbStripes)))))
        (local.get $inputPtr))

  ;; Initialize an XXH3-128 state struct
  (func (export "init128") (param $statePtr i32) (param $seed i64)
        (call $init-acc (i32.add (local.get $statePtr) (global.get $SO_128_ACC)))
        ;; Deriving from a zero seed reproduces the default secret, so the state
        ;; can always carry its own copy.
        (call $init-custom-secret
          (i32.add (local.get $statePtr) (global.get $SO_128_SECRET))
          (local.get $seed))
        (i32.store (i32.add (local.get $statePtr) (global.get $SO_128_BUFFERED_SIZE)) (i32.const 0))
        (i32.store (i32.add (local.get $statePtr) (global.get $SO_128_NB_STRIPES_SO_FAR)) (i32.const 0))
        (i64.store (i32.add (local.get $statePtr) (global.get $SO_128_TOTAL_LEN)) (i64.const 0))
        (i64.store (i32.add (local.get $statePtr) (global.get $SO_128_SEED)) (local.get $seed)))

  ;; Update an XXH3-128 state struct with an array of input bytes
  (func (export "update128") (param $statePtr i32) (param $inputPtr i32) (param $len i32)
        (local $end i32)
        (local $accPtr i32)
        (local $bufferPtr i32)
        (local $secretPtr i32)
        (local $soFarPtr i32)
        (local $bufferedSizePtr i32)
        (local $bufferedSize i32)
        (local $loadSize i32)
        (local.set $end (i32.add (local.get $inputPtr) (local.get $len)))
        (local.set $accPtr (i32.add (local.get $statePtr) (global.get $SO_128_ACC)))
        (local.set $bufferPtr (i32.add (local.get $statePtr) (global.get $SO_128_BUFFER)))
        (local.set $secretPtr (i32.add (local.get $statePtr) (global.get $SO_128_SECRET)))
        (local.set $soFarPtr (i32.add (local.get $statePtr) (global.get $SO_128_NB_STRIPES_SO_FAR)))
        (local.set $bufferedSizePtr (i32.add (local.get $statePtr) (global.get $SO_128_BUFFERED_SIZE)))
        (local.set $bufferedSize (i32.load (local.get $bufferedSizePtr)))
        (i64.store
          (i32.add (local.get $statePtr) (global.get $SO_128_TOTAL_LEN))
          (i64.add
            (i64.load (i32.add (local.get $statePtr) (global.get $SO_128_TOTAL_LEN)))
            (i64.extend_i32_u (local.get $len))))
        ;; The input still fits in the internal buffer, nothing to consume yet
        (if (i32.le_u (local.get $len) (i32.sub (i32.const 256) (local.get $bufferedSize)))
          (then
            (memory.copy
              (i32.add (local.get $bufferPtr) (local.get $bufferedSize))
              (local.get $inputPtr)
              (local.get $len))
            (i32.store
              (local.get $bufferedSizePtr)
              (i32.add (local.get $bufferedSize) (local.get $len)))
            (return)))
        ;; The internal buffer is partially filled, so fill it up and consume it
        (if (local.get $bufferedSize)
          (then
            (local.set $loadSize (i32.sub (i32.const 256) (local.get $bufferedSize)))
            (memory.copy
              (i32.add (local.get $bufferPtr) (local.get $bufferedSize))
              (local.get $inputPtr)
              (local.get $loadSize))
            (local.set $inputPtr (i32.add (local.get $inputPtr) (local.get $loadSize)))
            (drop
              (call $consume-stripes
                (local.get $accPtr)
                (local.get $soFarPtr)
                (local.get $bufferPtr)
                (i32.const 4)
                (local.get $secretPtr)))
            (i32.store (local.get $bufferedSizePtr) (i32.const 0))))
        (if (i32.gt_u (i32.sub (local.get $end) (local.get $inputPtr)) (i32.const 256))
          (then
            ;; Consume everything but the last, possibly partial, stripe
            (local.set $inputPtr
              (call $consume-stripes
                (local.get $accPtr)
                (local.get $soFarPtr)
                (local.get $inputPtr)
                (i32.div_u
                  (i32.sub (i32.sub (local.get $end) (i32.const 1)) (local.get $inputPtr))
                  (i32.const 64))
                (local.get $secretPtr)))
            ;; Keep the stripe preceding the leftover input at the end of the
            ;; buffer. A digest needs it to complete that last partial stripe,
            ;; and the leftover input itself goes to the start of the buffer.
            (memory.copy
              (i32.add (local.get $bufferPtr) (i32.const 192))
              (i32.sub (local.get $inputPtr) (i32.const 64))
              (i32.const 64))))
        ;; Buffer whatever input is left, which is always at least one byte
        (memory.copy
          (local.get $bufferPtr)
          (local.get $inputPtr)
          (i32.sub (local.get $end) (local.get $inputPtr)))
        (i32.store
          (local.get $bufferedSizePtr)
          (i32.sub (local.get $end) (local.get $inputPtr))))

  ;; Digest an XXH3-128 state struct into a hash value. Like the one-shot
  ;; version, the low 64 bits are written to $out and the high 64 bits to
  ;; $out + 8. The state is left untouched, so it can keep ingesting input.
  (func (export "digest128") (param $statePtr i32) (param $out i32)
        (local $totalLen i64)
        (local $bufferPtr i32)
        (local $secretPtr i32)
        (local $bufferedSize i32)
        (local $catchupSize i32)
        (local $lastStripePtr i32)
        (local.set $totalLen (i64.load (i32.add (local.get $statePtr) (global.get $SO_128_TOTAL_LEN))))
        (local.set $bufferPtr (i32.add (local.get $statePtr) (global.get $SO_128_BUFFER)))
        (local.set $secretPtr (i32.add (local.get $statePtr) (global.get $SO_128_SECRET)))
        ;; Short inputs are hashed in one shot, the buffer still holds every byte
        ;; that was fed in.
        (if (i64.le_u (local.get $totalLen) (i64.const 240))
          (then
            (call $xxh3-128
              (local.get $bufferPtr)
              (i32.wrap_i64 (local.get $totalLen))
              (i64.load (i32.add (local.get $statePtr) (global.get $SO_128_SEED)))
              (local.get $out))
            (return)))
        ;; Work on a copy of the accumulators to leave the state alone
        (memory.copy
          (global.get $ACC)
          (i32.add (local.get $statePtr) (global.get $SO_128_ACC))
          (i32.const 64))
        (local.set $bufferedSize (i32.load (i32.add (local.get $statePtr) (global.get $SO_128_BUFFERED_SIZE))))
        (if (i32.ge_u (local.get $bufferedSize) (i32.const 64))
          (then
            ;; Consume the whole stripes left in the buffer, again on a copy of
            ;; the stripe counter, then point at the remaining data.
            (i32.store
              (global.get $NB_STRIPES)
              (i32.load (i32.add (local.get $statePtr) (global.get $SO_128_NB_STRIPES_SO_FAR))))
            (drop
              (call $consume-stripes
                (global.get $ACC)
                (global.get $NB_STRIPES)
                (local.get $bufferPtr)
                (i32.div_u (i32.sub (local.get $bufferedSize) (i32.const 1)) (i32.const 64))
                (local.get $secretPtr)))
            (local.set $lastStripePtr
              (i32.sub (i32.add (local.get $bufferPtr) (local.get $bufferedSize)) (i32.const 64))))
          (else
            ;; Not enough buffered for a whole stripe, so rebuild one from the
            ;; stripe that update128 parked at the end of the buffer, followed
            ;; by what little is buffered at its start.
            (local.set $catchupSize (i32.sub (i32.const 64) (local.get $bufferedSize)))
            (memory.copy
              (global.get $LAST_STRIPE)
              (i32.sub (i32.add (local.get $bufferPtr) (i32.const 256)) (local.get $catchupSize))
              (local.get $catchupSize))
            (memory.copy
              (i32.add (global.get $LAST_STRIPE) (local.get $catchupSize))
              (local.get $bufferPtr)
              (local.get $bufferedSize))
            (local.set $lastStripePtr (global.get $LAST_STRIPE))))
        (call $accumulate-512
          (global.get $ACC)
          (local.get $lastStripePtr)
          ;; secretLimit - XXH_SECRET_LASTACC_START
          (i32.add (local.get $secretPtr) (i32.const 121)))
        (call $xxh3-128-finalize-long
          (global.get $ACC)
          (local.get $secretPtr)
          (local.get $totalLen)
          (local.get $out))))


