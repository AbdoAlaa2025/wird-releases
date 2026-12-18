set -e
export JAVA_HOME=$(ls -d ~/jdk-17* | head -1)
export ANDROID_HOME=$HOME/sdk
export ANDROID_SDK_ROOT=$HOME/sdk
export PATH=$JAVA_HOME/bin:$PATH
cd ~
mkdir -p w && cd w
openssl enc -d -aes-256-cbc -pbkdf2 -iter 100000 -in ~/src.enc -pass "pass:$P" | tar xf -
echo "sdk.dir=$HOME/sdk" > local.properties
ls
./gradlew :app:assembleRelease -PnoMinify --no-daemon --console=plain
echo BUILD_DONE
ls -la app/build/outputs/apk/release/
