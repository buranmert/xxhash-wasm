const u32_BYTES = 4;
const u64_BYTES = 8;

// XXH3, and therefore the 128-bit variant, works with a 192 byte secret and a
// 256 byte internal buffer.
const XXH3_SECRET_BYTES = 192;
const XXH3_INTERNAL_BUFFER_BYTES = 256;

// The xxh32 hash state struct:
const XXH32_STATE_SIZE_BYTES =
  u32_BYTES + // total_len
  u32_BYTES + // large_len
  u32_BYTES * 4 + // Accumulator lanes
  u32_BYTES * 4 + // Internal buffer
  u32_BYTES + // memsize
  u32_BYTES; // reserved

// The xxh64 hash state struct:
const XXH64_STATE_SIZE_BYTES =
  u64_BYTES + // total_len
  u64_BYTES * 4 + // Accumulator lanes
  u64_BYTES * 4 + // Internal buffer
  u32_BYTES + // memsize
  u32_BYTES + // reserved32
  u64_BYTES; // reserved64

// The xxh3-128 hash state struct:
const XXH128_STATE_SIZE_BYTES =
  u64_BYTES * 8 + // Accumulator lanes
  XXH3_SECRET_BYTES + // Secret derived from the seed
  XXH3_INTERNAL_BUFFER_BYTES + // Internal buffer
  u32_BYTES + // bufferedSize
  u32_BYTES + // nbStripesSoFar
  u64_BYTES + // totalLen
  u64_BYTES + // seed
  u64_BYTES * 5; // reserved, keeping whatever follows 64 byte aligned

// A 128-bit hash is too wide for a wasm return value, so the hash functions
// write it to memory instead, as two 64-bit halves.
const XXH128_HASH_SIZE_BYTES = u64_BYTES * 2;

export function xxhash(instance) {
  const {
    exports: {
      mem,
      dataOffset,
      xxh32,
      xxh64,
      xxh3_128,
      init32,
      update32,
      digest32,
      init64,
      update64,
      digest64,
      init128,
      update128,
      digest128,
    },
  } = instance;

  // XXH3 keeps its secret and some scratch space at the start of the wasm
  // memory, so everything we hand to wasm has to go after that region.
  const RESERVED_BYTES = dataOffset.value;

  let memory = new Uint8Array(mem.buffer);
  let memoryView = new DataView(mem.buffer);
  // Grow the wasm linear memory to accommodate length + offset bytes
  function growMemory(length, offset) {
    if (mem.buffer.byteLength < length + offset) {
      const extraPages = Math.ceil(
        // Wasm pages are spec'd to 64K
        (length + offset - mem.buffer.byteLength) / (64 * 1024),
      );
      mem.grow(extraPages);
      // After growing, the original memory's ArrayBuffer is detached, so we'll
      // need to replace our views over it with new ones over the new backing
      // ArrayBuffer.
      memory = new Uint8Array(mem.buffer);
      memoryView = new DataView(mem.buffer);
    }
  }

  // The h32, h64 and h128 streaming hash APIs are identical, so we can
  // implement them all by way of a templated call to this generalized function.
  function create(size, seed, init, update, digest) {
    // Ensure that we've actually got enough space in the wasm memory to store
    // the state blob for this hasher, along with the digest that is written
    // right after it.
    growMemory(size + XXH128_HASH_SIZE_BYTES, RESERVED_BYTES);

    // We'll hold our hashing state in this closure.
    const state = new Uint8Array(size);
    memory.set(state, RESERVED_BYTES);
    init(RESERVED_BYTES, seed);

    // Each time we interact with wasm, it may have mutated our state so we'll
    // need to read it back into our closed copy.
    state.set(memory.subarray(RESERVED_BYTES, RESERVED_BYTES + size));

    // Input, and the digest, live immediately after the state blob.
    const dataPtr = RESERVED_BYTES + size;

    return {
      update(input) {
        memory.set(state, RESERVED_BYTES);
        let length;
        if (typeof input === "string") {
          growMemory(input.length * 3, dataPtr);
          length = encoder.encodeInto(input, memory.subarray(dataPtr)).written;
        } else {
          // The only other valid input type is a Uint8Array
          growMemory(input.byteLength, dataPtr);
          memory.set(input, dataPtr);
          length = input.byteLength;
        }
        update(RESERVED_BYTES, dataPtr, length);
        state.set(memory.subarray(RESERVED_BYTES, RESERVED_BYTES + size));
        return this;
      },
      digest() {
        memory.set(state, RESERVED_BYTES);
        return digest(RESERVED_BYTES, dataPtr);
      },
    };
  }

  // Logical shift right makes it an u32, otherwise it's interpreted as an i32.
  function forceUnsigned32(i) {
    return i >>> 0;
  }

  // BigInts are arbitrary precision and signed, so to get the "correct" u64
  // value from the return, we'll need to force that interpretation.
  const u64Max = 2n ** 64n - 1n;
  function forceUnsigned64(i) {
    return i & u64Max;
  }

  // Read back a 128-bit hash. The canonical representation puts the high half
  // first, which is also what makes the hex string come out in the same order
  // as the reference implementation's.
  function readHash128(ptr) {
    return (
      (memoryView.getBigUint64(ptr + u64_BYTES, true) << 64n) |
      memoryView.getBigUint64(ptr, true)
    );
  }

  const encoder = new TextEncoder();
  const defaultSeed = 0;
  const defaultBigSeed = 0n;

  function h32(str, seed = defaultSeed) {
    // https://developer.mozilla.org/en-US/docs/Web/API/TextEncoder/encodeInto#buffer_sizing
    // By sizing the buffer to 3 * string-length we guarantee that the buffer
    // will be appropriately sized for the utf-8 encoding of the string.
    growMemory(str.length * 3, RESERVED_BYTES);
    return forceUnsigned32(
      xxh32(
        RESERVED_BYTES,
        encoder.encodeInto(str, memory.subarray(RESERVED_BYTES)).written,
        seed,
      ),
    );
  }

  function h64(str, seed = defaultBigSeed) {
    growMemory(str.length * 3, RESERVED_BYTES);
    return forceUnsigned64(
      xxh64(
        RESERVED_BYTES,
        encoder.encodeInto(str, memory.subarray(RESERVED_BYTES)).written,
        seed,
      ),
    );
  }

  function h128(str, seed = defaultBigSeed) {
    growMemory(str.length * 3 + XXH128_HASH_SIZE_BYTES, RESERVED_BYTES);
    const length = encoder.encodeInto(
      str,
      memory.subarray(RESERVED_BYTES),
    ).written;
    // The hash is written just past the input.
    const hashPtr = RESERVED_BYTES + length;
    xxh3_128(RESERVED_BYTES, length, seed, hashPtr);
    return readHash128(hashPtr);
  }

  return {
    h32,
    h32ToString(str, seed = defaultSeed) {
      return h32(str, seed).toString(16).padStart(8, "0");
    },
    h32Raw(inputBuffer, seed = defaultSeed) {
      growMemory(inputBuffer.byteLength, RESERVED_BYTES);
      memory.set(inputBuffer, RESERVED_BYTES);
      return forceUnsigned32(
        xxh32(RESERVED_BYTES, inputBuffer.byteLength, seed),
      );
    },
    create32(seed = defaultSeed) {
      return create(
        XXH32_STATE_SIZE_BYTES,
        seed,
        init32,
        update32,
        (statePtr) => forceUnsigned32(digest32(statePtr)),
      );
    },
    h64,
    h64ToString(str, seed = defaultBigSeed) {
      return h64(str, seed).toString(16).padStart(16, "0");
    },
    h64Raw(inputBuffer, seed = defaultBigSeed) {
      growMemory(inputBuffer.byteLength, RESERVED_BYTES);
      memory.set(inputBuffer, RESERVED_BYTES);
      return forceUnsigned64(
        xxh64(RESERVED_BYTES, inputBuffer.byteLength, seed),
      );
    },
    create64(seed = defaultBigSeed) {
      return create(
        XXH64_STATE_SIZE_BYTES,
        seed,
        init64,
        update64,
        (statePtr) => forceUnsigned64(digest64(statePtr)),
      );
    },
    h128,
    h128ToString(str, seed = defaultBigSeed) {
      return h128(str, seed).toString(16).padStart(32, "0");
    },
    h128Raw(inputBuffer, seed = defaultBigSeed) {
      growMemory(
        inputBuffer.byteLength + XXH128_HASH_SIZE_BYTES,
        RESERVED_BYTES,
      );
      memory.set(inputBuffer, RESERVED_BYTES);
      const hashPtr = RESERVED_BYTES + inputBuffer.byteLength;
      xxh3_128(RESERVED_BYTES, inputBuffer.byteLength, seed, hashPtr);
      return readHash128(hashPtr);
    },
    create128(seed = defaultBigSeed) {
      return create(
        XXH128_STATE_SIZE_BYTES,
        seed,
        init128,
        update128,
        (statePtr, hashPtr) => {
          digest128(statePtr, hashPtr);
          return readHash128(hashPtr);
        },
      );
    },
  };
}
