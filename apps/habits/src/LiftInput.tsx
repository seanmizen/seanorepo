import { useEffect, useState } from 'react';

/**
 * A 1RM attempt in kg. Empty means no attempt that day. The text stays as
 * typed (for example "102.") until it is a number.
 */
export const LiftInput = ({
  label,
  value,
  onChange,
}: {
  label: string;
  value: number | null;
  onChange: (v: number | null) => void;
}) => {
  const [text, setText] = useState(value === null ? '' : String(value));
  useEffect(() => {
    setText((t) =>
      Number(t) === value && t !== '' ? t : value === null ? '' : String(value),
    );
  }, [value]);
  return (
    <label className="lift">
      {label}
      <span className="lift-box">
        <input
          type="text"
          inputMode="decimal"
          placeholder="–"
          value={text}
          onChange={(e) => {
            const t = e.target.value.replace(',', '.');
            if (!/^\d{0,4}(\.\d{0,2})?$/.test(t)) return;
            setText(t);
            if (t === '') onChange(null);
            else if (!t.endsWith('.')) onChange(Number(t));
          }}
        />
        <span className="muted">kg</span>
      </span>
    </label>
  );
};
