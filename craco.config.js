module.exports = {
  jest: {
    configure: {
      moduleNameMapper: {
        //react-router 7 lists its entry points only in "exports", which CRA's Jest 27 ignores
        '^react-router-dom$': '<rootDir>/node_modules/react-router-dom/dist/index.js',
        '^react-router/dom$': '<rootDir>/node_modules/react-router/dist/development/dom-export.js',
      },
    },
  },
  webpack: {
    configure: (webpackConfig) => {
      return webpackConfig;
    },
  },
  devServer: (devServerConfig) => {
    // Remove deprecated/invalid options that are incompatible with webpack-dev-server v5
    delete devServerConfig.onAfterSetupMiddleware;
    delete devServerConfig.onBeforeSetupMiddleware;
    delete devServerConfig.https;
    
    // Convert https to server option if it was set
    if (process.env.HTTPS === 'true') {
      devServerConfig.server = 'https';
    }
    
    // Use the new setupMiddlewares API
    devServerConfig.setupMiddlewares = (middlewares, devServer) => {
      return middlewares;
    };
    
    return devServerConfig;
  },
};
