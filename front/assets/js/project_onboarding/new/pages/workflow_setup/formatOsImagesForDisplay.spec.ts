import { expect } from "chai";
import { formatOsImagesForDisplay } from "./formatOsImagesForDisplay";

describe(`formatOsImagesForDisplay`, () => {
  let display: string;

  describe(`with Ubuntu images in descending order`, () => {
    let images: string[];

    beforeEach(() => {
      images = [`ubuntu2404`, `ubuntu2204`];
      display = formatOsImagesForDisplay(images);
    });

    it(`lists versions in ascending order under one Ubuntu label`, () => {
      expect(display).to.equal(`Ubuntu 22.04 or 24.04`);
    });

    it(`leaves the original image order intact`, () => {
      expect(images).to.deep.equal([`ubuntu2404`, `ubuntu2204`]);
    });
  });

  describe(`with Xcode images with and without the macos- prefix`, () => {
    beforeEach(() => {
      display = formatOsImagesForDisplay([`macos-xcode16.4`, `xcode26`]);
    });

    it(`preserves decimal versions under one Xcode label`, () => {
      expect(display).to.equal(`Xcode 16.4 or 26`);
    });
  });

  describe(`with a mix of known and unknown images`, () => {
    beforeEach(() => {
      display = formatOsImagesForDisplay([`ubuntu2404`, `custom-linux`]);
    });

    it(`keeps the full image names`, () => {
      expect(display).to.equal(`custom-linux or ubuntu2404`);
    });
  });

  describe(`without images`, () => {
    beforeEach(() => {
      display = formatOsImagesForDisplay([]);
    });

    it(`returns an empty string`, () => {
      expect(display).to.equal(``);
    });
  });
});
