# Preinstalled libraries

Only these can be imported (besides "react", "swiftjsx" and your own files):

- zustand: `create` from "zustand"; `persist`, `createJSONStorage`, `devtools` from "zustand/middleware"; `useShallow` from "zustand/react/shallow"; `immer` middleware from "zustand/middleware/immer".
- @tanstack/react-query: `QueryClient`, `QueryClientProvider`, `useQuery`, `useMutation`, `useQueryClient` (see `network`).
- date-fns: `format`, `addDays`, `differenceInDays`, `startOfWeek`, `isSameDay`… (import by name from "date-fns").
- valibot: `import * as v from "valibot"`; `v.object`, `v.string`, `v.number`, `v.parse`, `v.safeParse`.
- immer: `produce`.
- nanoid: `nanoid()` for ids (or `crypto.randomUUID()`).
- jotai: `atom`, `useAtom`; `atomWithStorage` from "jotai/utils".

There's no npm install: anything else (lodash, axios, moment, uuid, styled-components, react-native) isn't available. Write the small helper yourself instead.
