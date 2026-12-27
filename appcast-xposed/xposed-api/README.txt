Compile-only stubs of the parts of the classic Xposed API (de.robv.android.xposed.*) this module uses. LSPosed provides
the real implementations in system_server at runtime, so build.sh compiles against these but keeps them OUT of the dex.
