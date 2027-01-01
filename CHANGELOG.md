# Changelog

All notable changes to DocKit are documented here. The format follows
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and version numbers follow
[Semantic Versioning](https://semver.org/).

## [Unreleased]

## [1.1.0] - 2027-01-01

### Added

- `TextRecognizer`: `recognize(_:languages:)` and `recognize(_:languages:timeout:)` recognize text in chosen languages,
  and `supportedLanguages()` lists what Vision offers. Without a choice, German and English stay the default.
- `RecognizedPage.skew`: how far the text on a scan is tilted. The value is not stored when a page is encoded
  and does not count when pages are compared.

### Fixed

- `InvisibleTextLayer`: Search matches and text selections were up to several letters away from the words in the image,
  most of all at the end of a line. PDFKit ignored how far a line was stretched; it now finds every word in its place.

## [1.0.1] - 2026-11-19

### Fixed

- `InvisibleTextLayer`: Long lines in tall boxes were squeezed horizontally, and PDFKit (Preview, Spotlight) then
  left out the end of the line when reading the text. Such lines now use a smaller font instead, so the whole line
  stays searchable.

## [1.0.0] - 2026-11-18

First version, extracted from Paper to me.

### Added

- `Localization`, `AppLanguage` and `loc(_:_:)` for German and English texts in code.
- `TextRecognizer` for local text recognition with Apple Vision, with `RecognizedPage`, `RecognizedLine` and
  `runWithTimeout`.
- `InvisibleTextLayer` to make scanned PDF pages searchable.

[Unreleased]: https://github.com/Hank1210/doc-kit/compare/1.1.0...HEAD
[1.1.0]: https://github.com/Hank1210/doc-kit/compare/1.0.1...1.1.0
[1.0.1]: https://github.com/Hank1210/doc-kit/compare/1.0.0...1.0.1
[1.0.0]: https://github.com/Hank1210/doc-kit/releases/tag/1.0.0
