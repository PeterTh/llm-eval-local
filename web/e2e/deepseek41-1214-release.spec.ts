import { readFile } from "node:fs/promises";
import { expect, test } from "@playwright/test";
import { parse } from "csv-parse/sync";

const repositoryName = process.env.GITHUB_REPOSITORY?.split("/")[1];
const basePath = process.env.GITHUB_ACTIONS === "true" && repositoryName ? `/${repositoryName}/` : "/";
const model = "deepseek-v4.1-flash-1214-oc-high";
const batch = "20261216-135024";
const original = "6215da45fd8c9e4d4860f5d395d056b80e63041b";
const corrected = "fe5713ca398f46eec59e6b4b53204f1496ecad40";

test("Flash 1214 timing corrections retain both source revisions", async ({ page }, testInfo) => {
  const id = `spmv_${model}_hybrid_r4`;
  await page.goto(`${basePath}#/run/${id}?model-set=all`);
  await expect(page.getByRole("heading", { name: "Validation passed", exact: true })).toBeVisible();
  await expect(page.getByText("Successful benchmark execution.", { exact: true })).toBeVisible();
  await expect(page.getByRole("link", { name: /Original generated source directory/ })).toHaveAttribute("href", new RegExp(`${original}/${batch}/${id}$`));
  await expect(page.getByRole("link", { name: /Timing-corrected source directory/ })).toHaveAttribute("href", new RegExp(`${corrected}/${batch}/${id}$`));
  for (const name of ["Finding", "Close-group comparison", "Correctness and timing", "Interpretation"]) {
    await expect(page.getByRole("heading", { name, exact: true })).toBeVisible();
  }
  await expect(page.getByRole("link", { name: "previous Sol 6.1 XHigh winner" })).toHaveAttribute("href", /spmv_gpt-6\.1-sol-xhigh_hybrid_r4\.md$/);
  expect(await page.evaluate(() => document.documentElement.scrollWidth)).toBeLessThanOrEqual(page.viewportSize()!.width);
  await page.screenshot({ path: testInfo.outputPath("flash1214-corrected.png"), fullPage: true });
});

test("Flash 1214 preserves external failures without benchmarking or correcting them", async ({ page }) => {
  for (const id of [`roomsim_${model}_cuda_r2`, `nbody_${model}_hybrid_r2`]) {
    await page.goto(`${basePath}#/run/${id}?model-set=all`);
    await expect(page.getByRole("heading", { name: "Stopped at stage 4", exact: true })).toBeVisible();
    await expect(page.getByText("Validation did not produce a benchmarkable program.", { exact: true })).toBeVisible();
    await expect(page.getByRole("link", { name: /Timing-corrected source directory/ })).toHaveCount(0);
    await expect(page.getByRole("link", { name: /Generated source directory/ })).toHaveAttribute("href", new RegExp(`${original}/${batch}/${id}$`));
  }
});

test("Flash 1214 cost uses all 220 complete tasks and the matching edition", async ({ page }, testInfo) => {
  await page.goto(`${basePath}#/cost?model=${model}`);
  await expect(page.locator(".cost_points path")).toHaveCount(1);
  const download = page.waitForEvent("download");
  await page.getByRole("button", { name: "Export", exact: true }).click();
  const rows = parse(await readFile((await (await download).path())!, "utf8"), { columns: true }) as Record<string, string>[];
  expect(rows).toHaveLength(1);
  expect(Number(rows[0]!.score_run_count)).toBe(220);
  expect(Number(rows[0]!.cost_run_count)).toBe(220);
  expect(Number(rows[0]!.unavailable_cost_run_count)).toBe(0);
  expect(Number(rows[0]!.estimated_mean_cost_usd)).toBeCloseTo(1.778425577 / 220, 10);
  await page.getByText("Accessible cost efficiency table", { exact: true }).click();
  const row = page.locator(".cost-data tbody tr");
  await expect(row).toContainText("DeepSeek V4.1 Flash 1214 High (OpenCode)");
  await expect(row.getByRole("link", { name: "Pricing source", exact: true })).toHaveAttribute("href", "https://openrouter.ai/deepseek/deepseek-v4.1-flash-1214");
  await page.screenshot({ path: testInfo.outputPath("flash1214-cost.png"), fullPage: true });
});

test("Flash 1214 shares the existing OpenCode methodology section", async ({ page }, testInfo) => {
  await page.goto(`${basePath}#/methodology`);
  await expect(page.getByRole("heading", { name: "OpenCode", exact: true })).toHaveCount(1);
  const harness = page.locator(".harness-record").filter({ has: page.getByRole("heading", { name: "OpenCode", exact: true }) });
  await expect(harness.getByText("DeepSeek V4.1 Flash High (OpenCode)", { exact: true })).toHaveCount(1);
  await expect(harness.getByText("DeepSeek V4.1 Flash 1214 High (OpenCode)", { exact: true })).toHaveAttribute("title", /invoked model opencode-go\/deepseek-v4.1-flash; reasoning effort high/);
  expect(await page.evaluate(() => document.documentElement.scrollWidth)).toBeLessThanOrEqual(page.viewportSize()!.width);
  await page.screenshot({ path: testInfo.outputPath("flash1214-methodology.png"), fullPage: true });
});

test("Flash editions have distinct cost and time chart labels", async ({ page }, testInfo) => {
  const narrow = testInfo.project.name === "mobile";
  for (const chart of ["cost", "time"]) {
    await page.goto(`${basePath}#/${chart}?model-set=all`);
    const labels = page.locator(`.${chart}_labels text`);
    for (const edition of ["", " 1214"]) {
      const expected = narrow ? `DS V4.1 Flash${edition}` : `DeepSeek V4.1 Flash${edition} High (OpenCode)`;
      await expect.poll(async () => (await labels.allTextContents()).filter((value) => value === expected).length).toBe(1);
    }
  }
});
