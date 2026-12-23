import { render, Button, VStack } from "swiftjsx";

// A button that's only a symbol: no title, no children.
render(<VStack><Button systemImage="chevron.left" buttonStyle="plain" onPress={() => {}} /></VStack>);
