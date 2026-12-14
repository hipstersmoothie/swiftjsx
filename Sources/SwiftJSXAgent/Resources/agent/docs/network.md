# Network

`fetch` reaches only the hosts in the manifest's `network` list: add them with set_manifest first (`network: ["api.open-meteo.com"]`). Images from the web need their host too. Use free APIs that need no key.

TanStack Query handles loading, errors, caching and refresh:

```tsx
import { QueryClient, QueryClientProvider, useQuery } from "@tanstack/react-query";
import { Navigator, Screen, List, Text, ProgressView, ContentUnavailable, Button } from "swiftjsx";

const client = new QueryClient();

type Fact = { text: string };

function Facts() {
  const { data, error, isLoading, refetch } = useQuery({
    queryKey: ["fact"],
    queryFn: async (): Promise<Fact> => {
      const response = await fetch("https://uselessfacts.jsph.pl/api/v2/facts/random?language=en");
      if (!response.ok) throw new Error(`HTTP ${response.status}`);
      return response.json();
    },
  });
  if (isLoading) return <ProgressView />;
  if (error) {
    return (
      <ContentUnavailable systemImage="wifi.exclamationmark" title="Couldn't load" description={error.message}>
        <Button title="Try Again" onPress={() => void refetch()} />
      </ContentUnavailable>
    );
  }
  return (
    <List onRefresh={async () => { await refetch(); }}>
      <Text>{data?.text}</Text>
    </List>
  );
}

export default function App() {
  return (
    <QueryClientProvider client={client}>
      <Navigator>
        <Screen title="Facts">
          <Facts />
        </Screen>
      </Navigator>
    </QueryClientProvider>
  );
}
```

- This example needs `network: ["uselessfacts.jsph.pl"]`.
- A fetch to an undeclared host fails with an error that names the host.
- Validate API data with valibot (`import * as v from "valibot"`) when its shape matters.
