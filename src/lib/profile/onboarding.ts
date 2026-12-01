export type AnswerValue = string | string[] | null;
export type Answer = { value: AnswerValue; labels?: Record<string, string> };
export type Choice = { id: string; label: string; enabled?: boolean };
export type Question = {
  id: string;
  label: string;
  type: "text" | "textarea" | "select" | "multi_select" | "photos";
  enabled?: boolean;
  required?: boolean;
  min?: number;
  max?: number;
  options?: Choice[];
};
export type Step = { id: string; title: string; questions: Question[] };
export type Limits = {
  min_photos: number;
  max_photos: number;
  min_interests: number;
  max_interests: number;
  max_bio: number;
};
export type OnboardingState = {
  id: string;
  version: number;
  revision: number;
  steps: Step[];
  answers: Record<string, Answer>;
  photos: { id: string; published: boolean }[];
  limits: Limits;
  progress: {
    visible: string[];
    completed: number;
    total: number;
    complete: boolean;
    invalid: string[];
    preview: {
      display_name?: string;
      department?: string;
      academic_year?: string;
      bio?: string;
      interest_labels?: string[];
      show_photos?: boolean;
    };
  };
};
export type ProfileRoute = "/onboarding" | "/profile";
export const previewStep = "__preview";

export function profileHref(route: ProfileRoute | "/dashboard", campus: string, step?: string, notice?: string) {
  const params = new URLSearchParams({ campus });
  if (step) params.set("step", step);
  if (notice) params.set("notice", notice);
  return `${route}?${params}`;
}

export function photoHref(campus: string, photo: string) {
  return `/api/profile-photos/${campus}/${photo}`;
}
