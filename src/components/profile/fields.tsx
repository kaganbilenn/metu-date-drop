"use client";

import { useState } from "react";
import type { Answer, AnswerValue, Limits, Question } from "@/lib/profile/onboarding";

function QuestionInput({ question, saved, value, limits, onChange }: {
  question: Question;
  saved?: Answer;
  value: AnswerValue;
  limits: Limits;
  onChange: (value: AnswerValue) => void;
}) {
  const options = question.options?.filter(({ enabled }) => enabled !== false) ?? [];
  const selected = Array.isArray(value) ? value : [];
  const retired = selected.filter((id) => !options.some((option) => option.id === id));
  const text = typeof value === "string" ? value : "";
  const max = question.id === "bio" ? Math.min(question.max ?? Infinity, limits.max_bio) : question.max;
  const minimum = question.id === "interests" ? Math.max(question.min ?? 0, limits.min_interests) : question.min;
  const maximum = question.id === "interests" ? Math.min(question.max ?? Infinity, limits.max_interests) : question.max;

  if (question.type === "multi_select") {
    return (
      <fieldset className="space-y-3">
        <legend className="text-sm font-semibold">{question.label}{question.required ? " · Gerekli" : ""}</legend>
        {!!minimum && <p className="text-sm text-profile-muted">{minimum}–{maximum} seçenek</p>}
        <div className="flex flex-wrap gap-2">
          {options.map((option) => (
            <label key={option.id} className="flex min-h-11 cursor-pointer items-center gap-2 rounded-lg border border-profile-border px-3 text-sm has-checked:border-profile-accent has-checked:bg-profile-surface">
              <input type="checkbox" checked={selected.includes(option.id)}
                disabled={retired.length > 0 || (!selected.includes(option.id) && selected.length >= (maximum ?? Infinity))}
                onChange={(event) => {
                  onChange(event.target.checked ? [...selected, option.id] : selected.filter((id) => id !== option.id));
                }} />
              {option.label}
            </label>
          ))}
        </div>
        {retired.length > 0 && (
          <p className="text-sm text-profile-muted">
            Önceki seçim: {retired.map((id) => saved?.labels?.[id] ?? id).join(", ")}.{" "}
            <button type="button" className="font-semibold underline" onClick={() => onChange(selected.filter((id) => !retired.includes(id)))}>
              Kullanımdan kalkan seçenekleri kaldır
            </button>
          </p>
        )}
      </fieldset>
    );
  }

  const id = `field-${question.id}`;
  return (
    <div className="space-y-2">
      <label htmlFor={id} className="block text-sm font-semibold">
        {question.label}{question.required ? " · Gerekli" : " · İsteğe bağlı"}
      </label>
      {question.type === "select" ? (
        <select id={id} value={text} className="profile-field" onChange={(event) => onChange(event.target.value || null)}>
          <option value="">Bir seçenek seç</option>
          {text && !options.some((option) => option.id === text) && (
            <option value={text}>{saved?.labels?.[text] ?? text} (önceki seçim)</option>
          )}
          {options.map((option) => <option key={option.id} value={option.id}>{option.label}</option>)}
        </select>
      ) : question.type === "textarea" ? (
        <textarea id={id} value={text} maxLength={max} rows={4} className="profile-field" onChange={(event) => onChange(event.target.value || null)} />
      ) : (
        <input id={id} value={text} maxLength={max} className="profile-field" onChange={(event) => onChange(event.target.value || null)} />
      )}
      {question.type === "textarea" && max !== undefined && <p className="text-xs text-profile-muted">{[...text].length}/{max}</p>}
    </div>
  );
}

export function DraftFields({ questions, answers, limits }: {
  questions: Question[];
  answers: Record<string, Answer>;
  limits: Limits;
}) {
  const [changes, setChanges] = useState<Record<string, AnswerValue>>({});
  return (
    <>
      <input type="hidden" name="patch" value={JSON.stringify(changes)} />
      {questions.map((question) => (
        <QuestionInput key={question.id} question={question} saved={answers[question.id]}
          value={Object.hasOwn(changes, question.id) ? changes[question.id] : answers[question.id]?.value ?? null}
          limits={limits} onChange={(value) => setChanges((current) => {
            const updated = { ...current };
            if (JSON.stringify(value) === JSON.stringify(answers[question.id]?.value ?? null)) delete updated[question.id];
            else updated[question.id] = value;
            return updated;
          })} />
      ))}
    </>
  );
}
