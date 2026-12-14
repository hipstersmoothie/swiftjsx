import { useState } from "react";
import { Navigator, Screen, Form, Section, TextField, Stepper, Toggle, LabeledContent, Text, format } from "swiftjsx";

// A tip splitter: change the inputs and the outputs into whatever the app calculates.
export default function App() {
  const [bill, setBill] = useState("");
  const [tipPercent, setTipPercent] = useState(18);
  const [people, setPeople] = useState(2);
  const [roundUp, setRoundUp] = useState(false);

  const amount = Number.parseFloat(bill) || 0;
  const total = amount * (1 + tipPercent / 100);
  const perPerson = roundUp ? Math.ceil(total / people) : total / people;

  return (
    <Navigator>
      <Screen title="Split">
        <Form>
          <Section header="Bill">
            <TextField value={bill} onChange={setBill} placeholder="Amount" keyboardType="decimal" />
            <Stepper value={tipPercent} onChange={setTipPercent} min={0} max={40} step={1} label={`Tip ${tipPercent}%`} />
            <Stepper value={people} onChange={setPeople} min={1} max={20} label={`${people} people`} />
            <Toggle value={roundUp} onChange={setRoundUp} label="Round up" />
          </Section>
          <Section header="Result">
            <LabeledContent label="Total">
              <Text>{format.currency(total, "USD")}</Text>
            </LabeledContent>
            <LabeledContent label="Each">
              <Text font="headline">{format.currency(perPerson, "USD")}</Text>
            </LabeledContent>
          </Section>
        </Form>
      </Screen>
    </Navigator>
  );
}
