#!/bin/bash
# Copy the Rust shared library into the macOS app bundle
RUST_LIB="${SRCROOT}/../rust/target/release/libp2p_chat_backend.dylib"
DEST_DIR="${BUILT_PRODUCTS_DIR}/${FRAMEWORKS_FOLDER_PATH}"

if [ -f "$RUST_LIB" ]; then
  mkdir -p "$DEST_DIR"
  cp "$RUST_LIB" "$DEST_DIR/"
  # Fix the install name so the app can find it
  install_name_tool -id "@rpath/libp2p_chat_backend.dylib" "$DEST_DIR/libp2p_chat_backend.dylib"
  codesign --force --sign - "$DEST_DIR/libp2p_chat_backend.dylib"
  echo "Copied and signed libp2p_chat_backend.dylib"
else
  echo "WARNING: Rust library not found at $RUST_LIB"
  echo "Build it with: cd rust && cargo build --release"
fi
