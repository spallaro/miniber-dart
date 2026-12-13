# ASN.1 modules from RFCs

Test data: ASN.1 modules extracted unmodified from RFCs (only the page headers and footers of the RFC text removed). They are **not** covered by the MIT license of MiniBer: each file keeps the notice required by the copyright policy of its RFC.

| File | RFC | Published | Policy | Notice in the file |
|------|-----|-----------|--------|--------------------|
| `SNMPv2-PDU.asn` | [RFC 3416](https://www.rfc-editor.org/rfc/rfc3416.txt) | December 2002 | RFC 2026: copies allowed "provided that the above copyright notice and this paragraph are included" | The Full Copyright Statement of the RFC |
| `KerberosV5Spec2.asn` | [RFC 4120](https://www.rfc-editor.org/rfc/rfc4120.txt) | July 2005 | BCP 78 (RFC 3978): code grant of section 3.3(a)(E) | Abbreviated notice of section 5.6(a) |
| `Lightweight-Directory-Access-Protocol-V3.asn` | [RFC 4511](https://www.rfc-editor.org/rfc/rfc4511.txt) | June 2006 | BCP 78 (RFC 3978) | Section 5.6(a) notice, already in the module |
| `PKIX1Explicit88.asn`, `PKIX1Implicit88.asn` | [RFC 5280](https://www.rfc-editor.org/rfc/rfc5280.txt) | May 2008 | BCP 78 (RFC 3978, updated by RFC 4748: IETF Trust) | Abbreviated notice of section 5.6(a) |
| `CryptographicMessageSyntax2004.asn`, `AttributeCertificateVersion1.asn` | [RFC 5652](https://www.rfc-editor.org/rfc/rfc5652.txt) | September 2009 | IETF Trust Legal Provisions: Code Components under the Revised BSD License | BSD license legend of TLP section 6.d (allowed by section 4.e) |
| The fifteen modules in `Rfc5912/` | [RFC 5912](https://www.rfc-editor.org/rfc/rfc5912.txt) | June 2010 | IETF Trust Legal Provisions: Code Components under the Revised BSD License | BSD license legend of TLP section 6.d (allowed by section 4.e) |
| The nine modules in `Rfc6268/` | [RFC 6268](https://www.rfc-editor.org/rfc/rfc6268.txt) | July 2011 | IETF Trust Legal Provisions: Code Components under the Revised BSD License | BSD license legend of TLP section 6.d (allowed by section 4.e) |
| The ten modules in `Rfc5911/` | [RFC 5911](https://www.rfc-editor.org/rfc/rfc5911.txt) | June 2010 | IETF Trust Legal Provisions: Code Components under the Revised BSD License | BSD license legend of TLP section 6.d (allowed by section 4.e) |
| `Rfc5083/CMS-AuthEnvelopedData-2007.asn` | [RFC 5083](https://www.rfc-editor.org/rfc/rfc5083.txt) | November 2007 | BCP 78 (RFC 3978, updated by RFC 4748: IETF Trust) | Abbreviated notice of section 5.6(a) |

Notes:

* For RFCs published between March 2005 and November 10, 2008 (4120, 4511, 5280), the IETF Trust FAQ (https://trustee.ietf.org/about/faq/) reads the RFC 3978 section 3.3(a)(E) grant as allowing code components to be "used, copied, distributed and modified in any manner", with the abbreviated notices of RFC 3978 section 5.6. The grant is formally made to the IETF, and the FAQ says it can't give definitive advice.
* RFC 5912 says it may contain material published before November 10, 2008, whose authors may not have allowed modifications outside the IETF Standards Process: its modules are here unmodified. They are in a folder of their own because they define again, with information objects, what the RFC 5280 modules define, and are read as a set of their own (`Rfc5912Tests.cs`).
* The modules of RFC 6268 (CMS written with information objects) import from those of RFC 5912, and are read with them (`Rfc6268Tests.cs`). The sample module `ModuleNumbers` of its section 4 is not among them: it is an illustration, not ASN.1 that can be read. They also import from modules of RFC 5911 and RFC 5083, which are not here: what comes from those is reported and left out.
* The modules of RFC 5911 (CMS and S/MIME written with information objects) complete those of RFC 5912 and RFC 6268: the three together import nothing from elsewhere, and are read without a diagnostic (`Rfc5911Tests.cs`). RFC 5911 has an eleventh module, `AlgorithmInformation-2009`, which is the one of RFC 5912 (they differ in comments and blank lines): it is here once, in `Rfc5912/`. Like RFC 5912, it says it may contain material from before November 10, 2008.
* The module of RFC 5083 is in the 1988 syntax, and is read with the CMS module of RFC 5652.
* "ASN.1 modules" are listed among the Code Components by the IETF Trust (Code Components list 3.0).
* No patent license is granted by any of these policies. The names of the Internet Society, IETF and IETF Trust may not be used to endorse MiniBer.

This summary is not legal advice.
