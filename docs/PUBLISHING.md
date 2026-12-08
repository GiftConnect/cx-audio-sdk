# Publishing the CX Audio SDK

The GitHub release distributes the Android AAR and the native iOS source tag.
React Native bindings are published on npm. The Android SDK is also configured
for Maven Central publishing.

Release versions are immutable. Before releasing, update
every repository version together, commit the release, and create a Git tag
whose name exactly matches the version (for example, `0.1.4`). Swift Package
Manager and the native CocoaPod can use that tag directly.

## Android and Maven Central

The Android artifact coordinates are:

```text
io.github.giftconnect:cx-audio-sdk:0.1.4
```

The `android` module uses the Gradle Maven Publish Plugin to generate the AAR,
POM, source artifact, documentation artifact, and signatures required by
Maven Central.

Before the first release:

1. Create a Central Publisher Portal account.
2. Register and verify the `io.github.giftconnect` namespace.
3. Create a Central Portal user token.
4. Create a GPG signing key and publish its public key.

Keep all credentials outside the repository. For a local release, put them in
the user-level `~/.gradle/gradle.properties` file:

```properties
mavenCentralUsername=TOKEN_USERNAME
mavenCentralPassword=TOKEN_PASSWORD
signing.keyId=KEY_ID
signing.password=KEY_PASSWORD
signing.secretKeyRingFile=/absolute/path/to/secring.gpg
```

CI can instead use the plugin's `ORG_GRADLE_PROJECT_...` environment
variables, including an ASCII-armored in-memory signing key.

Build and inspect the publication locally without uploading or requiring the
release signing key:

```sh
./gradlew :android:assembleRelease \
  :android:generatePomFileForMavenPublication \
  :android:sourceReleaseJar \
  :android:javaDocReleaseJar
```

The generated AAR and supplemental artifacts are under `android/build`, and
the generated POM is under
`android/build/publications/maven/pom-default.xml`. A full
`publishToMavenLocal` invocation also runs signing and therefore requires the
GPG properties listed above.

Upload a signed release to the Central Portal for validation:

```sh
./gradlew :android:publishToMavenCentral
```

After validation, publish it from the Central Portal. To upload and release in
one explicit command instead, use:

```sh
./gradlew :android:publishAndReleaseToMavenCentral
```

## iOS through Git

Use the Git tag with Swift Package Manager or point CocoaPods directly at the
native SDK's Git repository:

```ruby
pod 'CxAudioSDK', :git => 'https://github.com/GiftConnect/cx-audio-sdk.git', :tag => '0.1.4'
```

CocoaPods Trunk is read-only for new releases. The lowercase
`cx-audio-sdk.podspec` is the React Native bridge bundled with the npm package.
Keep its native `CxAudioSDK` dependency at the same version and declare the
Git-tagged pod in the app's Podfile or Expo `extraPods` configuration.

Run `pod lib lint CxAudioSDK.podspec` to validate the local native podspec and
`pod spec lint CxAudioSDK.podspec` after pushing the matching tag.

## React Native and npm

The root `package.json` publishes the React Native bindings to npm. Its
included `cx-audio-sdk.podspec` depends on the native `CxAudioSDK` pod at the
same version, so make the matching Git tag available before publishing the npm
package.

Inspect exactly what npm will receive:

```sh
npm run check:react-native
npm pack --dry-run
```

After the matching Git tag is public, authenticate with npm and publish:

```sh
npm whoami
npm publish --access public
```
