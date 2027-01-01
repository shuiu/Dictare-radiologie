# Dictare radiologică

Pagina: https://shuiu.github.io/Dictare-radiologie/

Dictare în română cu text în timp real, șabloane inserate prin cheie dictată, semne și prescurtări RM recunoscute pe sunet, sugestii de corectură după oprire, verificare, apoi publicare. Microfonul este citit direct de pagină, iar vocea este transcrisă de un model care rulează în browser: sunetul nu pleacă de pe dispozitiv. Rapoartele rămân în browser. Variantă de probă: nu introduce date reale de pacient.

La prima folosire se descarcă circa 135 MB. „Reglează pe vocea mea” afișează 30 de fraze de citit și adaptează recunoașterea local; pagina învață și din corecturile făcute înainte de publicare. Ce învață rămâne în browser.

Textele șabloanelor sunt exemple de pornire, neverificate medical. Fiecare utilizator le verifică și le adaptează înainte de folosire.

## Licențe
- Recunoașterea vocală: [Jackrabbit 110M (Romanian)](https://huggingface.co/surogate/jackrabbit-110m-ro), Surogate/Invergent, [CC BY-NC 4.0](https://creativecommons.org/licenses/by-nc/4.0/), **numai uz necomercial**. Derivat din nvidia/parakeet-tdt_ctc-110m (CC BY 4.0). Modificări: exportat în ONNX, comprimat la 8 biți, împărțit în bucăți (`motor/enc.*.bin`, `pred.onnx`, `joint.onnx`).
- Modelul de limbă `motor/limba.bin.gz`, [CC BY-NC-SA 4.0](https://creativecommons.org/licenses/by-nc-sa/4.0/), **numai uz necomercial**: statistici de cuvinte calculate din [MedQARo](https://github.com/ana-rogoz/MedQARo) (CC BY-NC-SA 4.0), după refacerea diacriticelor și eliminarea expresiilor care apar la mai puțin de trei pacienți, și din pagini românești din [FineWeb-2](https://huggingface.co/datasets/HuggingFaceFW/fineweb-2) (ODC-By 1.0). Nu conține textele.
- [ONNX Runtime Web](https://github.com/microsoft/onnxruntime), MIT. În `ort-wasm-simd-threaded.mjs` este redusă memoria maximă cerută, ca să pornească pe iPhone.
- [Silero VAD](https://github.com/snakers4/silero-vad), MIT.
- Dicționarul de cuvinte: derivat din dicționarul Hunspell pentru română, GPL/LGPL/MPL.
