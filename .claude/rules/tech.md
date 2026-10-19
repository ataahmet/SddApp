## Technology (non-negotiable)
- Kotlin, **Java 17**, `compileSdk 35`, `minSdk 23`, `targetSdk 35`.
- DI: **Hilt** (Koin forbidden). Async: **RxJava2** (`Single`/`Completable`); **coroutines/suspend/Flow FORBIDDEN**.
- Network: Retrofit + **Gson** (`@SerializedName`)**;
- UI: Android Views + **Compose, Navigation safeargs.
- Storage: `Source` abstraction (PaperDB). Logging: **Timber** (`Log.*`/`println` forbidden).
