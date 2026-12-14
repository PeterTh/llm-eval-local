import { readFile } from "node:fs/promises";
import { expect, test } from "@playwright/test";
import { parse } from "csv-parse/sync";

const repositoryName = process.env.GITHUB_REPOSITORY?.split("/")[1];
const basePath = process.env.GITHUB_ACTIONS === "true" && repositoryName ? `/${repositoryName}/` : "/";
const model = "muse-ember-1.1-oc-medium";
const batch = "20261210-142124";
const original = "a58bc9dd2ca63ddbb71223d63b0769c93fbe7e81";
const corrected = "355bac073e2883ecc78283a8b25b6f05f3196041";

test("Ember timing corrections retain both source revisions", async ({ page }, testInfo) => {
  const id = `cahn-hilliard_${model}_mpi_r3`;
  await page.goto(`${basePath}#/run/${id}?model-set=all`);
  await expect(page.getByRole("heading", { name: "Validation passed", exact: true })).toBeVisible();
  await expect(page.getByText("Successful benchmark execution.", { exact: true })).toBeVisible();
  await expect(page.getByRole("link", { name: /Original generated source directory/ })).toHaveAttribute("href", new RegExp(`${original}/${batch}/${id}$`));
  await expect(page.getByRole("link", { name: /Timing-corrected source directory/ })).toHaveAttribute("href", new RegExp(`${corrected}/${batch}/${id}$`));
  expect(await page.evaluate(() => document.documentElement.scrollWidth)).toBeLessThanOrEqual(page.viewportSize()!.width);
  await page.screenshot({ path: testInfo.outputPath("ember-corrected.png"), fullPage: true });
});

test("Ember task timeout remains valid with explicitly partial usage", async ({ page }, testInfo) => {
  const errors: string[] = [];
  page.on("pageerror", (error) => errors.push(error.message));
  const id = `qtclustering_${model}_omp_r2`;
  await page.goto(`${basePath}#/run/${id}?model-set=all`);
  await expect(page.getByText("Generation time limit reached.", { exact: true })).toBeVisible();
  await expect(page.getByRole("heading", { name: "Validation passed", exact: true })).toBeVisible();
  await expect(page.getByText("Successful benchmark execution.", { exact: true })).toBeVisible();
  await expect(page.getByRole("heading", { name: "Estimated API cost unavailable", exact: true })).toBeVisible();
  await expect(page.getByText("Usage is incomplete: at least 479,884 tokens", { exact: false })).toBeVisible();
  await expect(page.getByRole("link", { name: /Generated source directory/ })).toHaveAttribute("href", new RegExp(`${original}/${batch}/${id}$`));
  await expect(page.getByRole("link", { name: /Termination evidence/ })).toHaveAttribute("href", new RegExp(`batches/${batch}/generation/observations\\.jsonl$`));
  await expect(page.getByRole("link", { name: /Timing-corrected source directory/ })).toHaveCount(0);
  await expect(page.getByText("Model-caused protocol failure.", { exact: true })).toHaveCount(0);
  expect(await page.evaluate(() => document.documentElement.scrollWidth)).toBeLessThanOrEqual(page.viewportSize()!.width);
  await page.screenshot({ path: testInfo.outputPath("ember-generation-timeout.png"), fullPage: true });
  expect(errors).toEqual([]);
});

test("Ember validation and benchmark failures retain distinct outcomes", async ({ page }) => {
  await page.goto(`${basePath}#/run/roomsim_${model}_cuda_r1?model-set=all`);
  await expect(page.getByRole("heading", { name: "Stopped at stage 4", exact: true })).toBeVisible();
  await expect(page.getByText("Validation did not produce a benchmarkable program.", { exact: true })).toBeVisible();
  await page.goto(`${basePath}#/run/matmul_${model}_omp_r5?model-set=all`);
  await expect(page.getByRole("heading", { name: "Validation passed", exact: true })).toBeVisible();
  await expect(page.getByText("Benchmark execution failed.", { exact: true })).toBeVisible();
});

test("Ember cost retains all scores but only complete-task prices", async ({ page }, testInfo) => {
  await page.goto(`${basePath}#/cost?model=${model}`);
  await expect(page.locator(".cost_points path")).toHaveCount(1);
  const download = page.waitForEvent("download");
  await page.getByRole("button", { name: "Export", exact: true }).click();
  const rows = parse(await readFile((await (await download).path())!, "utf8"), { columns: true }) as Record<string, string>[];
  expect(rows).toHaveLength(1);
  expect(Number(rows[0]!.score_run_count)).toBe(220);
  expect(Number(rows[0]!.cost_run_count)).toBe(219);
  expect(Number(rows[0]!.unavailable_cost_run_count)).toBe(1);
  expect(Number(rows[0]!.estimated_mean_cost_usd)).toBeCloseTo(3.664992842 / 219, 10);
  await page.getByText("Accessible cost efficiency table", { exact: true }).click();
  const row = page.locator(".cost-data tbody tr");
  await expect(row).toContainText("Muse Ember 1.1 Medium (OpenCode)");
  await expect(row.getByRole("link", { name: "Pricing source", exact: true })).toHaveAttribute("href", "https://dev.meta.ai/models/muse-ember");
  await page.screenshot({ path: testInfo.outputPath("ember-cost.png"), fullPage: true });
});

test("Ember shares the existing OpenCode methodology section", async ({ page }, testInfo) => {
  await page.goto(`${basePath}#/methodology`);
  await expect(page.getByRole("heading", { name: "OpenCode", exact: true })).toHaveCount(1);
  const harness = page.locator(".harness-record").filter({ has: page.getByRole("heading", { name: "OpenCode", exact: true }) });
  await expect(harness.getByText("Muse Ember 1.1 Medium (OpenCode)", { exact: true })).toHaveAttribute("title", /invoked model opencode-go\/muse-ember-1.1-free; reasoning effort medium/);
  expect(await page.evaluate(() => document.documentElement.scrollWidth)).toBeLessThanOrEqual(page.viewportSize()!.width);
  await page.screenshot({ path: testInfo.outputPath("ember-methodology.png"), fullPage: true });
});
