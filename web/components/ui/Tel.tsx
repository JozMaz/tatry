/** a phone number that can be tapped and never breaks across lines, e.g. <Tel number="+48 601 100 300" /> */
export function Tel({ number }: { number: string }) {
  return (
    <a href={`tel:${number.replace(/\s/g, "")}`} className="whitespace-nowrap">
      {number}
    </a>
  );
}
