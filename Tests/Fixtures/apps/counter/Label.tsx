import { Text } from "swiftjsx";

export function Label({ count }: { count: number }) {
  return <Text>{`Count: ${count}`}</Text>;
}
