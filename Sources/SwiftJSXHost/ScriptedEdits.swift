import Foundation

/// One turn of a scripted conversation: what the person asks, the edits the
/// agent makes, and what it says back. Until the agent exists (M3) the
/// editor plays these, so the create screen, the compiler, the type checker
/// and hot updates can be tried and tested end to end.
public struct ScriptStep: Sendable {
    public let prompt: String
    public let reply: String
    public let edits: [Edit]

    public init(prompt: String, reply: String, edits: [Edit]) {
        self.prompt = prompt
        self.reply = reply
        self.edits = edits
    }
}

extension MiniApp {
    /// A new, empty app (what the create screen starts from).
    public static func blank(id: String = "local.app-\(UUID().uuidString.prefix(8).lowercased())",
                             name: String = "New App") -> MiniApp {
        MiniApp(
            manifest: MiniAppManifest(id: id, name: name, icon: .init(symbol: "sparkles", color: "indigo")),
            sources: ["App.tsx": """
            import { Navigator, Screen, VStack, Image, Text } from "swiftjsx";

            export default function App() {
              return (
                <Navigator>
                  <Screen title="New Gadget">
                    <VStack spacing={12} padding={24}>
                      <Image systemName="sparkles" font="largeTitle" foregroundStyle="indigo" />
                      <Text font="title3" textAlignment="center">Your gadget shows up here.</Text>
                    </VStack>
                  </Screen>
                </Navigator>
              );
            }

            """])
    }
}

extension ScriptStep {
    /// Builds a tip splitter in five turns: a first version, a feature that
    /// hot-updates with state kept, a refactor into two files that leaves a
    /// type error (the checker catches it; the app still runs), the fix, and
    /// a last touch.
    public static let tipSplitter: [ScriptStep] = [
        ScriptStep(
            prompt: "Make me a tip calculator.",
            reply: "Here's a tip calculator: type the bill and pick a tip.",
            edits: [
                .manifest { $0.name = "Tip Splitter"; $0.icon = .init(symbol: "percent", color: "green"); $0.description = "Split the bill and the tip" },
                .write("App.tsx", """
                import { useState } from "react";
                import { Navigator, Screen, Form, Section, TextField, Picker, LabeledContent, Text } from "swiftjsx";

                const TIPS = [10, 15, 18, 20, 25];

                export default function App() {
                  const [bill, setBill] = useState("42.00");
                  const [tip, setTip] = useState(18);
                  const amount = Number.parseFloat(bill) || 0;
                  const tipAmount = (amount * tip) / 100;
                  return (
                    <Navigator>
                      <Screen title="Tip Splitter">
                        <Form>
                          <Section header="Bill">
                            <TextField value={bill} onChange={setBill} placeholder="0.00" keyboardType="decimal" />
                          </Section>
                          <Section header="Tip">
                            <Picker value={tip} onChange={setTip} pickerStyle="segmented"
                              options={TIPS.map((t) => ({ value: t, label: `${t}%` }))} />
                          </Section>
                          <Section header="Total">
                            <LabeledContent label="Tip"><Text>{money(tipAmount)}</Text></LabeledContent>
                            <LabeledContent label="Total"><Text fontWeight="semibold">{money(amount + tipAmount)}</Text></LabeledContent>
                          </Section>
                        </Form>
                      </Screen>
                    </Navigator>
                  );
                }

                function money(value: number) {
                  return `$${value.toFixed(2)}`;
                }

                """),
            ]),
        ScriptStep(
            prompt: "Split it between friends.",
            reply: "Added a stepper for how many people, and each person's share.",
            edits: [
                .write("App.tsx", """
                import { useState } from "react";
                import { Navigator, Screen, Form, Section, TextField, Picker, Stepper, LabeledContent, Text } from "swiftjsx";

                const TIPS = [10, 15, 18, 20, 25];

                export default function App() {
                  const [bill, setBill] = useState("42.00");
                  const [tip, setTip] = useState(18);
                  const [people, setPeople] = useState(2);
                  const amount = Number.parseFloat(bill) || 0;
                  const tipAmount = (amount * tip) / 100;
                  const total = amount + tipAmount;
                  return (
                    <Navigator>
                      <Screen title="Tip Splitter">
                        <Form>
                          <Section header="Bill">
                            <TextField value={bill} onChange={setBill} placeholder="0.00" keyboardType="decimal" />
                          </Section>
                          <Section header="Tip">
                            <Picker value={tip} onChange={setTip} pickerStyle="segmented"
                              options={TIPS.map((t) => ({ value: t, label: `${t}%` }))} />
                          </Section>
                          <Section header="People">
                            <Stepper value={people} onChange={setPeople} min={1} max={20} label={`${people} ${people === 1 ? "person" : "people"}`} />
                          </Section>
                          <Section header="Total">
                            <LabeledContent label="Tip"><Text>{money(tipAmount)}</Text></LabeledContent>
                            <LabeledContent label="Total"><Text>{money(total)}</Text></LabeledContent>
                            <LabeledContent label="Each"><Text fontWeight="semibold">{money(total / people)}</Text></LabeledContent>
                          </Section>
                        </Form>
                      </Screen>
                    </Navigator>
                  );
                }

                function money(value: number) {
                  return `$${value.toFixed(2)}`;
                }

                """),
            ]),
        ScriptStep(
            prompt: "Round each share up to whole dollars, with a switch.",
            reply: "Moved the math into split.ts and added a Round Up switch.",
            edits: [
                .write("split.ts", """
                export type Split = { tip: number; total: number; each: number };

                /** The tip, the total and each person's share; `roundUp` rounds the share up to whole dollars. */
                export function split(bill: number, tipPercent: number, people: number, roundUp: boolean): Split {
                  const tip = (bill * tipPercent) / 100;
                  const exact = (bill + tip) / people;
                  const each = roundUp ? Math.ceil(exact) : exact;
                  return { tip, total: each * people, each };
                }

                export function money(value: number) {
                  return `$${value.toFixed(2)}`;
                }

                """),
                // The slip a model makes: the string from the text field goes in as the bill.
                .write("App.tsx", appWithSplit(billArgument: "bill")),
            ]),
        ScriptStep(
            prompt: "Fix the type error.",
            reply: "split() takes the bill as a number: I passed the parsed amount instead of the text.",
            edits: [.write("App.tsx", appWithSplit(billArgument: "amount"))]),
        ScriptStep(
            prompt: "Make the share stand out.",
            reply: "Each person's share is now big and green at the top.",
            edits: [.write("App.tsx", appWithSplit(billArgument: "amount", highlight: true))]),
    ]

    private static func appWithSplit(billArgument: String, highlight: Bool = false) -> String {
        let share = highlight ? """
                          <Section>
                            <VStack spacing={4} frame={{ maxWidth: "infinity" }} padding={{ vertical: 8 }}>
                              <Text font="subheadline" foregroundStyle="secondary">Each person pays</Text>
                              <Text font="largeTitle" fontWeight="bold" foregroundStyle="green">{money(result.each)}</Text>
                            </VStack>
                          </Section>

            """ : ""
        return """
        import { useState } from "react";
        import { Navigator, Screen, Form, Section, TextField, Picker, Stepper, Toggle, LabeledContent, Text\(highlight ? ", VStack" : "") } from "swiftjsx";
        import { split, money } from "./split";

        const TIPS = [10, 15, 18, 20, 25];

        export default function App() {
          const [bill, setBill] = useState("42.00");
          const [tip, setTip] = useState(18);
          const [people, setPeople] = useState(2);
          const [roundUp, setRoundUp] = useState(false);
          const amount = Number.parseFloat(bill) || 0;
          const result = split(\(billArgument), tip, people, roundUp);
          return (
            <Navigator>
              <Screen title="Tip Splitter">
                <Form>
        \(share)          <Section header="Bill">
                    <TextField value={bill} onChange={setBill} placeholder="0.00" keyboardType="decimal" />
                  </Section>
                  <Section header="Tip">
                    <Picker value={tip} onChange={setTip} pickerStyle="segmented"
                      options={TIPS.map((t) => ({ value: t, label: `${t}%` }))} />
                  </Section>
                  <Section header="People">
                    <Stepper value={people} onChange={setPeople} min={1} max={20} label={`${people} ${people === 1 ? "person" : "people"}`} />
                    <Toggle value={roundUp} onChange={setRoundUp} label="Round up" />
                  </Section>
                  <Section header="Total">
                    <LabeledContent label="Tip"><Text>{money(result.tip)}</Text></LabeledContent>
                    <LabeledContent label="Total"><Text>{money(result.total)}</Text></LabeledContent>
                    <LabeledContent label="Each"><Text fontWeight="semibold">{money(result.each)}</Text></LabeledContent>
                  </Section>
                </Form>
              </Screen>
            </Navigator>
          );
        }

        """
    }
}

extension ScriptStep {
    /// The tip splitter as a demo for people: four turns, in plain words, and none of them
    /// leaves a mistake (the third and its fix are one).
    public static let demo: [ScriptStep] = {
        let steps = tipSplitter
        return [
            steps[0],
            ScriptStep(prompt: steps[1].prompt, reply: "Done. Pick how many people, and see what each one owes.", edits: steps[1].edits),
            ScriptStep(prompt: steps[2].prompt, reply: "There's a Round Up switch now.", edits: steps[2].edits + steps[3].edits),
            steps[4],
        ]
    }()
}
