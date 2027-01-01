/*
Shaker Folio Regular. This font subset, including the metrics, is OFL-1.1.

Copyright 2015 Google LLC. All Rights Reserved.
Shaker Folio is a modified, renamed subset of Noto Sans 2.004.

SIL OPEN FONT LICENSE Version 1.1 - 26 February 2007

PREAMBLE

The goals of the Open Font License (OFL) are to stimulate
worldwide development of collaborative font projects,
to support the font creation efforts
of academic and linguistic communities,
and to provide a free and open framework
in which fonts may be shared and improved
in partnership with others.

The OFL allows the licensed fonts to be used, studied,
modified and redistributed freely
as long as they are not sold by themselves.
The fonts, including any derivative works,
can be bundled, embedded,
redistributed and/or sold with any software
provided that any reserved names are not used
by derivative works.
The fonts and derivatives, however,
cannot be released under any other type of license.
The requirement for fonts to remain under this license
does not apply to any document
created using the fonts or their derivatives.

DEFINITIONS

"Font Software" refers to the set of files
released by the Copyright Holder(s) under this license
and clearly marked as such.
This may include source files, build scripts and documentation.

"Reserved Font Name" refers to any names specified as such
after the copyright statement(s).

"Original Version" refers to the collection
of Font Software components
as distributed by the Copyright Holder(s).

"Modified Version" refers to any derivative
made by adding to, deleting, or substituting --
in part or in whole --
any of the components of the Original Version,
by changing formats
or by porting the Font Software to a new environment.

"Author" refers to any designer, engineer, programmer,
technical writer or other person
who contributed to the Font Software.

PERMISSION & CONDITIONS

Permission is hereby granted, free of charge,
to any person obtaining a copy of the Font Software,
to use, study, copy, merge, embed, modify, redistribute,
and sell modified and unmodified copies of the Font Software,
subject to the following conditions:

1) Neither the Font Software nor any of its individual components,
in Original or Modified Versions,
may be sold by itself.

2) Original or Modified Versions of the Font Software
may be bundled, redistributed and/or sold with any software,
provided that each copy contains the above copyright notice
and this license.
These can be included either as stand-alone text files,
human-readable headers or in the appropriate
machine-readable metadata fields within text or binary files
as long as those fields can be easily viewed by the user.

3) No Modified Version of the Font Software may use
the Reserved Font Name(s)
unless explicit written permission is granted
by the corresponding Copyright Holder.
This restriction only applies to the primary font name
as presented to the users.

4) The name(s) of the Copyright Holder(s)
or the Author(s) of the Font Software
shall not be used to promote,
endorse or advertise any Modified Version,
except to acknowledge the contribution(s)
of the Copyright Holder(s) and the Author(s)
or with their explicit written permission.

5) The Font Software,
modified or unmodified, in part or in whole,
must be distributed entirely under this license,
and must not be distributed under any other license.
The requirement for fonts to remain under this license
does not apply to any document
created using the Font Software.

TERMINATION

This license becomes null and void
if any of the above conditions are not met.

DISCLAIMER

THE FONT SOFTWARE IS PROVIDED "AS IS",
WITHOUT WARRANTY OF ANY KIND, EXPRESS OR IMPLIED,
INCLUDING BUT NOT LIMITED TO
ANY WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT
OF COPYRIGHT, PATENT, TRADEMARK, OR OTHER RIGHT.
IN NO EVENT SHALL THE COPYRIGHT HOLDER BE LIABLE
FOR ANY CLAIM, DAMAGES OR OTHER LIABILITY,
INCLUDING ANY GENERAL, SPECIAL, INDIRECT,
INCIDENTAL, OR CONSEQUENTIAL DAMAGES,
WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE,
ARISING FROM, OUT OF THE USE OR INABILITY TO USE
THE FONT SOFTWARE OR FROM OTHER DEALINGS IN THE FONT SOFTWARE.

Reproduction in an empty directory:
1. Extract usr/share/fonts/truetype/noto/NotoSans-Regular.ttf from Ubuntu
   fonts-noto-core 20201225-2. The SHA-256 is checked below.
2. Save this notice from the Copyright line through the last SOFTWARE.
   line, with a final LF, as OFL.txt. Use Python 3, fontTools 4.69.1 and
   zlib 1.3 to run the recipe below. It prints the TTF size and SHA-256,
   then the metrics and zlib stream as separate base64 strings.
3. Expected TTF: 54032 eba8ec6759f09efe820b62b8594b661b77b1f0e2432df7c1af3207dde5a6d62a

import base64, hashlib, pathlib, struct, textwrap, zlib
from fontTools import subset
from fontTools.ttLib import TTFont
source = pathlib.Path("NotoSans-Regular.ttf")
assert hashlib.sha256(source.read_bytes()).hexdigest() == "89c3c497f618fdaa0b2d1e98fef93582f28c71debd2c4a8cdf41f190ced2909d"
font = TTFont(source, recalcTimestamp=False)
options = subset.Options()
options.hinting = False
options.layout_features = []
options.name_IDs = [0, 1, 2, 3, 4, 5, 6, 9, 13, 14]
job = subset.Subsetter(options=options)
job.populate(unicodes=set(range(0x370, 0x530)) | set(range(0x1F00, 0x2000)))
job.subset(font)
names = {1: "Shaker Folio", 3: "1.0;ShakerFolio-Regular", 4: "Shaker Folio Regular",
         5: "Version 1.0", 6: "ShakerFolio-Regular", 13: pathlib.Path("OFL.txt").read_text()}
for record in font["name"].names:
    if record.nameID in names:
        record.string = names[record.nameID].encode(record.getEncoding())
font.save("ShakerFolio.ttf")
data = pathlib.Path("ShakerFolio.ttf").read_bytes()
cmap = {name: point for point, name in font.getBestCmap().items()}
assert len(cmap) == len(font.getBestCmap()) == 658 and font["head"].unitsPerEm == 1000
metrics = b"".join(struct.pack(">HH", cmap.get(name, 0), font["hmtx"][name][0]) for name in font.getGlyphOrder())
def encode(blob):
    return textwrap.fill(base64.b64encode(blob).decode("ascii"), width=100)
print(len(data), hashlib.sha256(data).hexdigest())
print(encode(metrics))
print(encode(zlib.compress(data, 9)))
*/
import Foundation

enum OfficePDFTypeface {
    // Indexed by glyph ID. Each record stores a Unicode point (zero for
    // unmapped components) and the advance in 1/1000 em, both UInt16 BE.
    static let metrics = Data(base64Encoded: """
        AAACWAAAAQwAAAEMAAACfwAAAooAAAJ4AAACLAAAAuUAAAFTAAABEQAAAmsAAAOLAAAC+AAAAw0AAAJdAAADDQAAAiUAAAIsAAAD
        ogAAAkoAAAI2AAACPAAAARkAAAIxAAAB4AAAAmcAAAI0AAACagAAAQIAAAECAAACXQAAAmcAAAJnAAAB3wAAAxIAAAIRAAAB/gAA
        AkQAAAEZAAACbwAAAQwAAANxAAACXQAAA2AAAAJnAAACagAAAhYAAAF5AAABhwAAALcAAAG/AAABtwOEAkEDhQJBA4YCfwOHAQwD
        iAKBA4kDOgOKAdADjAM7A44C0QOPAzMDkAFaA5ECfwOSAooDkwIMA5QCRQOVAiwDlgI8A5cC5QOYAw0DmQFTA5oCawObAmADnAOL
        A50C+AOeAisDnwMNA6AC2wOhAl0DowI6A6QCLAOlAjYDpgMkA6cCSgOoAyQDqQMOA6oBUwOrAjYDrAJnA60B4wOuAmoDrwFaA7AC
        ZQOxAmcDsgJ3A7MCBgO0AlwDtQHjA7YB5AO3AmoDuAJTA7kBWgO6AhYDuwIeA7wCbwO9AiMDvgHdA78CXQPAApMDwQJdA8IB5APD
        AmkDxAHfA8UCZQPGAtUDxwInA8gC+QPJAw4DygFaA8sCZQPMAl0DzQJlA84DDgQBAiwEAgLlBAMCDAQEAoMEBQIlBAYBUwQHAVME
        CAERBAkDqAQKA74ECwLlBAwCagQOAnAEDwLbBBACfwQRAmcEEgKKBBMCDAQUArMEFQIsBBYDVgQXAkwEGAMABBkDAAQaAmoEGwLE
        BBwDiwQdAuUEHgMNBB8C2wQgAl0EIQJ4BCICLAQjAnAEJAMkBCUCSgQmAuUEJwK6BCgEDQQpBBEEKgK0BCsDWgQsAoIELQJ5BC4E
        HAQvAn8EMAIxBDECVwQyAkAEMwGxBDQCRQQ1AjQENgLuBDcB6gQ4AoMEOQKDBDoCEQQ7AkIEPALqBD0CfQQ+Al0EPwJwBEACZwRB
        AeAEQgHcBEMB/gREAtUERQIRBEYCeARHAmUESAOCBEkDigRKArgESwMKBEwCUgRNAe4ETgNEBE8CLwRRAjQEUgJqBFMBsQRUAe8E
        VQHfBFYBAgRXAQIEWAECBFkDSgRaA3YEWwJqBFwCEQReAf4EXwJyBJACFASRAbQD0QJvA9ICPAPWA1gEAAIsBA0DAARQAjQEXQKD
        BGADlwRhAxUEYgKjBGMCegRkA5oEZQLmBGYCqwRnAjwEaAOhBGkDDARqAtkEawKABGwD2ARtA1EEbgJLBG8B6gRwAyQEcQL5BHID
        DgRzAl0EdAJ7BHUCBAR2AnsEdwIEBHgExAR5BEcEegM1BHsCkwR8BAIEfQOIBH4DlwR/AxUEgAKDBIEB7ASCAmEEiAAABIkAAASK
        AxEEiwKTBIwCZwSNAlIEjgJlBI8CZwSSAhIEkwGyBJQCiwSVAhUElgOIBJcDHASYAkwEmQHqBJoCngSbAi0EnAJqBJ0CEQSeAmoE
        nwIWBKACtQShAm8EogLzBKMCkQSkAy8EpQLiBKYEIASnA18EqAMLBKkCggSqAngEqwHgBKwCLAStAdsErgI2BK8B/ASwAjYEsQH8
        BLICdwSzAigEtANeBLUC1AS2Ar8EtwJtBLgCugS5Al4EugK6BLsCagS8A1EEvQKZBL4DUQS/ApkEwAFTBMEDVgTCAu4EwwK4BMQC
        MATFAs8ExgJLBMcC2wTIAm0EyQL0BMoClgTLAroEzAJlBM0DlQTOAvMEzwFTBNACfwTRAjEE0gJ/BNMCMQTUA3EE1QNgBNYCLATX
        AjQE2ALjBNkCNATaAuME2wI0BNwDVgTdAu4E3gJMBN8B6gTgAkgE4QHyBOIDAATjAoME5AMABOUCgwTmAw0E5wJdBOgDDgTpAl0E
        6gMOBOsCXQTsAnkE7QHuBO4CcATvAf4E8AJwBPEB/gTyAnAE8wH+BPQCugT1AmUE9gISBPcBsQT4A1oE+QMKBPoCEgT7AbIE/AJ4
        BP0CJgT+AkoE/wIRBQACZwUBAmcFAgOGBQMDgwUEA4kFBQMpBQYCeQUHAhkFCAPaBQkDWwUKA/cFCwOVBQwC+AUNAoIFDgLLBQ8C
        kAUQAk0FEQHjBRICyAUTAkoAAAJ4AAAB4AAAAjQDdADdA3UA3QN6AkEDewHgA3wB4AN9AeADfgEMA9ACTgPTAsED1AI8A9UC1QPX
        AooD2AL7A9kCXQPaAmUD2wHkA9wCFgPdAcsD3gHvA98CLAPgAlED4QIJA/ACigPxAl0D8gHgA/MBAgP0Aw4D9QHvA/YB7gP3Al0D
        +AJnA/kCeAP6A4sD+wLWA/wCXQP9AngD/gJ4A/8CeAUaAw0FGwJnBRwDogUdAxIfAAJnHwECZx8CAmcfAwJnHwQCZx8FAmcfBgJn
        HwcCZx8IAn8fCQJ/HwoC5B8LAuwfDALPHw0C0B8OAtQfDwLUHxAB4x8RAeMfEgHjHxMB4x8UAeMfFQHjHxgCfR8ZAn0fGgMQHxsD
        Cx8cAwEfHQMBHyACah8hAmofIgJqHyMCah8kAmofJQJqHyYCah8nAmofKAMwHykDOR8qA78fKwO4HywDyB8tA8EfLgPRHy8Dyx8w
        AVofMQFaHzIBWh8zAVofNAFaHzUBWh82AVofNwFaHzgByB85AcIfOgJYHzsCSR88AmgfPQJoHz4Cah8/AmsfQAJdH0ECXR9CAl0f
        QwJdH0QCXR9FAl0fSAM2H0kDTx9KA+UfSwPgH0wDrR9NA64fUAJlH1ECZR9SAmUfUwJlH1QCZR9VAmUfVgJlH1cCZR9ZAr4fWwNP
        H10DYx9fA4wfYAMOH2EDDh9iAw4fYwMOH2QDDh9lAw4fZgMOH2cDDh9oAzUfaQNFH2oD4R9rA90fbAO3H20DuB9uA7QfbwPWH3AC
        Zx9xAmcfcgHjH3MB4x90AmofdQJqH3YBWh93AVofeAJdH3kCXR96AmUfewJlH3wDDh99Aw4fgAJnH4ECZx+CAmcfgwJnH4QCZx+F
        AmcfhgJnH4cCZx+IA88fiQPPH4oENB+LBD4fjAQoH40EKh+OBDQfjwQ0H5ACah+RAmofkgJqH5MCah+UAmoflQJqH5YCah+XAmof
        mASWH5kEkB+aBScfmwUmH5wFHB+dBRwfngUvH58FJR+gAw4foQMOH6IDDh+jAw4fpAMOH6UDDh+mAw4fpwMOH6gEoR+pBK8fqgU7
        H6sFOx+sBR4frQUhH64FER+vBRwfsAJnH7ECZx+yAmcfswJnH7QCZx+2AmcftwJnH7gCfx+5An8fugJ/H7sCfx+8A9kfvQECH74C
        QR+/AQIfwAJRH8ECRB/CAmofwwJqH8QCah/GAmofxwJqH8gCcx/JAnAfygMxH8sDOx/MBD8fzQJBH84CQR/PAlEf0AFaH9EBWh/S
        AVof0wFaH9YBWh/XAVof2AFTH9kBUx/aAbcf2wG+H90CQR/eAkEf3wJRH+ACZR/hAmUf4gJlH+MCZR/kAl0f5QJdH+YCZR/nAmUf
        6AI2H+kCNh/qAscf6wLPH+wCsx/tAkEf7gJBH+8CQR/yAw4f8wMOH/QDDh/2Aw4f9wMOH/gDXB/5Ay0f+gNTH/sDLx/8BGgf/QJB
        H/4BAgUUA7IFFQMpBRYDJgUXAzIFGAOMBRkDcAUeAmoFHwIRBSAD8QUhAzIFIgRDBSMDawUkAukFJQKDBSYC2QUnAoIAAAECBSgC
        3AUqBXsFLAK1BS4CyQUpAnIFKwSMBS0CUwUvAkoDcAG7A3ICfAN2AwADzwJmA38BEQNxAYcDcwIQA3cCgwAAAAAEgwAABIQAAASF
        AAAEhgAABIcAAA==
        """, options: .ignoreUnknownCharacters)
}
