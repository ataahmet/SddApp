## Dependency Injection
- Binds dependencies with the correct lifetime.
- A feature's data/domain dependencies are **`@ActivityRetainedScoped`** (`ActivityRetainedComponent`); `@Singleton`/`@ActivityScoped` FORBIDDEN.
- Repository binding via `@Binds`; only a scope annotation on `@Inject constructor` classes (no manual `@Provides`). A Repository is bound in its feature's Module.
- Exception (stays Singleton, wider scope): /Retrofit/OkHttp, general utils.
- **DON'T (di — non-negotiable):**
  1. ✗ `@InstallIn(SingletonComponent)`/`@Singleton` for a feature Repository/DataSource/UseCase/Observer.
  2. ✗ Binding feature dependencies with `@ActivityScoped` (`ActivityComponent`).
  3. ✗ Injecting a narrow-scope (ActivityRetained/Activity) dependency into a wide-scope (Singleton) class.
  4. ✗ Writing a manual `@Provides` for constructor-injected classes.
  5. ✗ Binding the same Repository in more than one `@Module`.
