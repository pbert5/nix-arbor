import hudson.security.ProjectMatrixAuthorizationStrategy
import hudson.util.Secret
import jenkins.model.IdStrategy
import jenkins.model.Jenkins
import jenkins.model.JenkinsLocationConfiguration
import java.nio.file.Files
import java.nio.file.StandardCopyOption
import org.jenkinsci.plugins.matrixauth.PermissionEntry
import org.jenkinsci.plugins.oic.OicSecurityRealm
import org.jenkinsci.plugins.oic.OicServerWellKnownConfiguration

def jenkins = Jenkins.get()
def credentialDirectory = new File(System.getenv('CREDENTIALS_DIRECTORY'))
def clientSecret = new File(credentialDirectory, 'oidc-secret').text.trim()
def subject = new File(credentialDirectory, 'oidc-owner').text.trim()
def issuer = System.getenv('ARBOR_JENKINS_ISSUER')
def discoveryUrl = issuer + '.well-known/openid-configuration'
def rootUrl = 'http://127.0.0.1:9481/'
def bootstrapState = new File(jenkins.rootDir, '.arbor-oidc-state')

if (!(clientSecret ==~ /[A-Za-z0-9_-]{64}/) || !(subject ==~ /[0-9a-f]{64}/)) {
    throw new IllegalStateException('Invalid Arbor OIDC credentials')
}

def state = bootstrapState.text.trim()
if (state == 'pending') {
    def provider = new OicServerWellKnownConfiguration(discoveryUrl)
    provider.setScopesOverride('openid profile email')
    def realm = new OicSecurityRealm(
        'arbor-jenkins', Secret.fromString(clientSecret), provider, false,
        new IdStrategy.CaseSensitive(), new IdStrategy.CaseSensitive()
    )
    realm.createProxyAwareResourceRetriver()
    realm.setUserNameField('sub')
    realm.setTokenFieldToCheckKey('email_verified')
    realm.setTokenFieldToCheckValue('true')
    realm.setRootURLFromRequest(false)

    def authorization = new ProjectMatrixAuthorizationStrategy()
    authorization.add(Jenkins.ADMINISTER, PermissionEntry.user(subject))
    authorization.add(Jenkins.READ, PermissionEntry.group('authenticated'))

    JenkinsLocationConfiguration.get().setUrl(rootUrl)
    jenkins.setAuthorizationStrategy(authorization)
    jenkins.setSecurityRealm(realm)
    jenkins.save()
    def complete = Files.createTempFile(jenkins.rootDir.toPath(), '.arbor-oidc-state-', '.tmp')
    Files.writeString(complete, 'ready\n')
    Files.move(complete, bootstrapState.toPath(),
               StandardCopyOption.ATOMIC_MOVE, StandardCopyOption.REPLACE_EXISTING)
} else if (state != 'ready') {
    throw new IllegalStateException('Unexpected Arbor OIDC bootstrap state')
}

def realm = jenkins.securityRealm
def authorization = jenkins.authorizationStrategy
if (!(realm instanceof OicSecurityRealm)
        || realm.getClientId() != 'arbor-jenkins'
        || realm.getClientSecret().getPlainText() != clientSecret
        || realm.isDisableSslVerification()
        || !(realm.getServerConfiguration() instanceof OicServerWellKnownConfiguration)
        || realm.getServerConfiguration().getWellKnownOpenIDConfigurationUrl() != discoveryUrl
        || JenkinsLocationConfiguration.get().getUrl() != rootUrl
        || realm.getUserNameField() != 'sub'
        || realm.getTokenFieldToCheckKey() != 'email_verified'
        || realm.getTokenFieldToCheckValue() != 'true'
        || !(authorization instanceof ProjectMatrixAuthorizationStrategy)
        || !authorization.hasExplicitPermission(PermissionEntry.user(subject), Jenkins.ADMINISTER)
        || jenkins.getACL().hasPermission2(Jenkins.ANONYMOUS2, Jenkins.READ)) {
    throw new IllegalStateException('Review the Arbor Jenkins OIDC realm and owner binding')
}

// Upgrade only the previous unconfigured group claim, after validating
// the existing subject, private realm and project permissions above.
def adminRole = PermissionEntry.group('arbor-developer-admin')
if (!realm.getGroupsFieldName() && !authorization.hasExplicitPermission(adminRole, Jenkins.ADMINISTER)) {
    realm.setGroupsFieldName('arbor_developer_roles')
    authorization.add(Jenkins.ADMINISTER, adminRole)
    jenkins.save()
}
if (realm.getGroupsFieldName() != 'arbor_developer_roles'
        || !authorization.hasExplicitPermission(adminRole, Jenkins.ADMINISTER)) {
    throw new IllegalStateException('Review the Arbor Jenkins administrator role')
}
