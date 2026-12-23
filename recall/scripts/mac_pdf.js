// macOS built-in PDFKit and Vision, scripted with osascript. No installs needed.
// text <pdf>                 -> JSON array with one string per page
// render <pdf> <page> <png>  -> writes the page as an image
// ocr <image>...             -> JSON array with recognised text per image
ObjC.import('Quartz'); ObjC.import('Vision'); ObjC.import('AppKit');

function open(path) {
  const doc = $.PDFDocument.alloc.initWithURL($.NSURL.fileURLWithPath(path));
  if (doc.isNil()) throw new Error('Cannot open PDF');
  if (doc.isLocked) throw new Error('PDF is password protected');
  return doc;
}

function ocr(path) {
  const request = $.VNRecognizeTextRequest.alloc.init;
  request.recognitionLevel = 0;
  request.usesLanguageCorrection = true;
  // Hindi needs a recent macOS; unsupported languages would fail the request.
  const supported = ObjC.deepUnwrap(request.supportedRecognitionLanguagesAndReturnError(Ref())) || [];
  request.recognitionLanguages = $(['en-US', 'hi-IN'].filter(l => supported.includes(l)));
  const handler = $.VNImageRequestHandler.alloc.initWithURLOptions($.NSURL.fileURLWithPath(path), $({}));
  const problem = Ref();
  if (!handler.performRequestsError($([request]), problem)) throw new Error('Text recognition failed: ' + ObjC.unwrap(problem[0].localizedDescription));
  const lines = [];
  for (let i = 0; i < request.results.count; i++) {
    const best = request.results.objectAtIndex(i).topCandidates(1);
    if (best.count) lines.push(ObjC.unwrap(best.objectAtIndex(0).string));
  }
  return lines.join('\n');
}

function run(argv) {
  const [command, ...args] = argv;
  if (command === 'text') {
    const doc = open(args[0]), pages = [];
    for (let i = 0; i < doc.pageCount; i++) pages.push(ObjC.unwrap(doc.pageAtIndex(i).string) || '');
    return JSON.stringify(pages);
  }
  if (command === 'render') {
    const page = open(args[0]).pageAtIndex(Number(args[1]) - 1);
    const image = page.thumbnailOfSizeForBox($.NSMakeSize(1700, 2200), 0);
    const bitmap = $.NSBitmapImageRep.imageRepWithData(image.TIFFRepresentation);
    const png = bitmap.representationUsingTypeProperties(4, $({}));
    if (!png.writeToFileAtomically(args[2], true)) throw new Error('Cannot write image');
    return args[2];
  }
  if (command === 'ocr') return JSON.stringify(args.map(ocr));
  throw new Error('Unknown command');
}
