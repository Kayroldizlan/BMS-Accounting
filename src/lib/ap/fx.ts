/** Realised FX on AP allocation. Positive means a loss: the advance cost more MYR than the bill. */
export function realisedApFx(advanceFunctional: string, payableFunctional: string): { loss: string; gain: string } {
  const scale = 10000n;
  const parse = (value: string) => {
    const [whole = "0", fraction = ""] = value.split(".");
    return BigInt(whole) * scale + BigInt((fraction + "0000").slice(0, 4));
  };
  const format = (value: bigint) => {
    const whole = value / scale;
    const fraction = (value % scale).toString().padStart(4, "0");
    return `${whole.toString()}.${fraction}`;
  };
  const difference = parse(advanceFunctional) - parse(payableFunctional);
  if (difference > 0n) return { loss: format(difference), gain: "0.0000" };
  if (difference < 0n) return { loss: "0.0000", gain: format(-difference) };
  return { loss: "0.0000", gain: "0.0000" };
}
