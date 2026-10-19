## Architecture & Data Flow
- Dependency direction: **presentation → domain ← data** (data and presentation don't know each other, domain is pure).
- **Each layer's job in one sentence:** `data` fetches/writes data, `domain` runs the business rule and produces Response→ViewEntity, `presentation` only observes the state and binds it to the UI.
