//
//  _SondeFoundationModels.swift
//  Gramatix
//
//  GARDE DE COMPILATION POUR LE SDK.
//
//  `AppleProvider` enveloppe tous ses appels dans `#if canImport(FoundationModels)`
//  pour pouvoir compiler partout. L'effet de bord est désagréable : ouvert avec
//  un SDK trop ancien, le projet compilerait SANS ERREUR et livrerait une
//  application où le modèle d'Apple est silencieusement absent.
//
//  Ce fichier transforme ce silence en arrêt net, avec une phrase lisible.
//
//  LE NOM EST PROVISOIRE, et c'est de ma faute. Ce fichier est né le 29/12
//  comme une sonde jetable ; une fois supprimé, le système de compilation d'
//  Xcode a continué à le réclamer, parce que sa liste de fichiers vit dans
//  DerivedData. Après un `rm -rf ~/Library/Developer/Xcode/DerivedData/Gramatix-*`,
//  il peut être renommé `AppleSDKGuard.swift` sans rien changer d'autre.
//

#if !canImport(FoundationModels)
#error("Gramatix a besoin du SDK macOS 26 ou plus récent : FoundationModels est absent de celui-ci.")
#endif
