import { expect, test } from "@playwright/test";

const repo = process.env.GITHUB_REPOSITORY?.split("/")[1];
const basePath = process.env.GITHUB_ACTIONS === "true" && repo ? "/" + repo + "/" : "/";

test("Astra 6.3 reviews link the measured revision, comparison and diagnostics", async ({ page }, testInfo) => {
  const id = "roomsim_gpt-6.3-astra-medium_mpi_r3";
  await page.goto(basePath + "#/run/" + id);
  for (const [label, revision] of [
    [/Original generated source directory/, "e571930ccc0ec4192ca2ac8179850f063e795ad4"],
    [/Timing-corrected source directory/, "e46c43889e8b3b4cab28f74a8bb8b0b6b099406b"],
  ] as const) {
    await expect(page.getByRole("link", { name: label })).toHaveAttribute("href", new RegExp(revision + "/20261219-150532/" + id + "$"));
  }
  await expect(page.getByRole("link", { name: "rank-zero phase reports" })).toHaveAttribute("href", /2026-12-20-astra63-roomsim-phases.json$/);
  await expect(page.getByRole("heading", { name: "Close-group comparison", exact: true })).toBeVisible();
  expect(await page.evaluate(() => document.documentElement.scrollWidth)).toBeLessThanOrEqual(page.viewportSize()!.width);
  await page.screenshot({ path: testInfo.outputPath("astra63-mpi-review.png"), fullPage: true });

  await page.goto(basePath + "#/run/black-scholes_gpt-6.3-astra-medium_cuda_r1");
  await expect(page.getByRole("link", { name: "controlled comparisons" })).toHaveAttribute("href", /2026-12-20-astra63-medium-outlier-probes.json$/);
  await expect(page.getByRole("link", { name: /Timing-corrected source directory/ })).toHaveCount(0);
  await expect(page.getByText("1.206 ms", { exact: true })).toBeVisible();
  expect(await page.evaluate(() => document.documentElement.scrollWidth)).toBeLessThanOrEqual(page.viewportSize()!.width);
  await page.screenshot({ path: testInfo.outputPath("astra63-cuda-diagnostic.png"), fullPage: true });
});
